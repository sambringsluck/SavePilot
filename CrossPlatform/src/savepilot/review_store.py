"""Version-bound decisions shared by separate portable engine processes."""
from contextlib import closing, contextmanager
import os
from pathlib import Path
import sqlite3

from . import core


class OutdatedReview(OSError):
    pass


def revision(path: Path) -> str:
    stat = path.stat()
    return ":".join(str(value) for value in (
        stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns,
    ))


def _key(path: Path) -> str:
    return os.path.normcase(str(path.resolve()))


def _database() -> Path:
    return core.data_directory() / "review-decisions-v1.sqlite3"


def _connect(database: Path):
    connection = sqlite3.connect(database, timeout=15)
    connection.execute("CREATE TABLE IF NOT EXISTS handled (path TEXT PRIMARY KEY, revision TEXT NOT NULL)")
    return connection


def _matches(connection, path: Path, stamp: str) -> bool:
    row = connection.execute("SELECT revision FROM handled WHERE path=?", (_key(path),)).fetchone()
    return row == (stamp,)


@contextmanager
def receipt_reader():
    """Share one connection per scan. A read sees commits from other sidecars."""
    connection = None
    database = _database()

    def lookup(path, stamp):
        nonlocal connection
        if connection is None:
            if not database.exists():
                return False
            connection = _connect(database)
        return _matches(connection, path, stamp)

    try:
        yield lookup
    finally:
        if connection is not None:
            connection.close()


def handled(path: Path, stamp: str) -> bool:
    database = _database()
    if not database.exists():
        return False
    with closing(_connect(database)) as connection:
        return _matches(connection, path, stamp)


def analyze_pending(path: Path, analyze, lookup=handled):
    """Read the same revision through extraction and drop decisions completed concurrently."""
    stamp = revision(path)
    if lookup(path, stamp):
        return None
    result = analyze()
    if revision(path) != stamp or lookup(path, stamp):
        return None
    return stamp, result


def decide(source: Path, expected: str, move=None) -> tuple[Path, str | None]:
    database = _database()
    database.parent.mkdir(parents=True, exist_ok=True)
    with closing(_connect(database)) as connection, connection:
        # Keep or move must verify the displayed revision inside the writer lock.
        connection.execute("BEGIN IMMEDIATE")
        if revision(source) != expected or _matches(connection, source, expected):
            raise OutdatedReview("文件已更新或已处理，请复查当前版本。")
        source_key = _key(source)
        target = move() if move else source
        records = [(source_key, expected)]
        final_stamp = expected
        if target != source:
            final_stamp = revision(target)
            # Moves can change device, inode or ctime. Size and mtime of the
            # transferred contents should survive; a concurrent edit must requeue.
            if final_stamp.split(":")[2:4] == expected.split(":")[2:4]:
                records.append((_key(target), final_stamp))
            else:
                final_stamp = None
        connection.executemany("INSERT OR REPLACE INTO handled (path, revision) VALUES (?, ?)", records)
    return target, final_stamp
