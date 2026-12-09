"""Exercise the packaged desktop engine across fresh processes and an isolated user profile."""
import json
import os
from pathlib import Path
import subprocess
import tempfile


def check(engine: Path, sandbox: Path) -> None:
    home = sandbox / "profile"
    home.mkdir()
    env = dict(os.environ, HOME=str(home), USERPROFILE=str(home),
               APPDATA=str(home / "Roaming"), LOCALAPPDATA=str(home / "Local"),
               XDG_DATA_HOME=str(home / "data"))

    def run(*args, rejected=False):
        result = subprocess.run([engine, *map(str, args)], cwd=sandbox, env=env,
                                capture_output=True, timeout=90)
        if rejected:
            assert result.returncode != 0, "The engine accepted a different action than the desktop authorized"
            assert json.loads(result.stderr.decode("utf-8"))["error"], "The refusal must explain the failure"
            return
        if result.returncode:
            raise RuntimeError(f"{args[0]} failed: {result.stderr.decode('utf-8', errors='replace')}")
        return json.loads(result.stdout.decode("utf-8"))

    doctor = run("doctor")
    assert doctor["pdf"], "PyInstaller did not include PDF support"
    assert Path(doctor["data_directory"]).resolve().is_relative_to(home), "State escaped the test profile"

    inbox, archive = sandbox / "Inbox", sandbox / "Archive"
    inbox.mkdir()
    archive.mkdir()
    source = inbox / "河流 worksheet.txt"
    original = b"Geography worksheet. Explain the water cycle and surface runoff.\r\n"
    revised = original + "第二课：比较河流侵蚀与沉积。\r\n".encode()
    source.write_bytes(original)

    def scan():
        row, = run("scan", "--watch", inbox, "--root", archive, "--review")
        assert Path(row["source"]) == source
        return row

    first = scan()
    assert first["actionable"] is True
    run("keep", "--source", source, "--revision", first["revision"])
    kept = scan()
    assert kept["actionable"] is False and kept["revision"] == first["revision"]
    assert source.read_bytes() == original

    source.write_bytes(revised)
    edited = scan()
    assert edited["actionable"] is True and edited["revision"] != first["revision"]
    occupied = archive / source.name
    existing = b"File already in the destination.\r\n"
    occupied.write_bytes(existing)
    confirm = ("confirm", "--source", source, "--destination", archive,
               "--revision", edited["revision"], "--name", occupied.name)
    run(*confirm, "--expected-action", "keep", rejected=True)
    assert occupied.read_bytes() == existing and source.read_bytes() == revised

    moved = run(*confirm, "--expected-action", "move")
    actual = Path(moved["destination"])
    assert actual == archive / f"{source.stem} 2{source.suffix}" and not source.exists()
    assert actual.read_bytes() == revised and occupied.read_bytes() == existing
    assert run("analyze", "--review", "--file", actual, "--root", archive) is None
    assert run("analyze", "--review", "--file", occupied, "--root", archive) is not None


if __name__ == "__main__":
    binaries = Path(__file__).resolve().parents[1] / "src-tauri" / "binaries"
    engine, = binaries.glob("savepilot-engine-*")
    with tempfile.TemporaryDirectory() as temp:
        check(engine, Path(temp).resolve())
    print("Packaged engine passed PDF, keep, edit, collision, move and receipt checks.")
