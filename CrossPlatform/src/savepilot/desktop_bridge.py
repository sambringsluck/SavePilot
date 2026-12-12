from __future__ import annotations

import argparse
import importlib.util
import json
import os
import shutil
import stat
import sys
from contextlib import nullcontext
from dataclasses import asdict
from pathlib import Path

from . import __version__, review_store
from .core import (
    Suggestion,
    confirm_move,
    data_directory,
    discover_profiles,
    extract,
    profiles_for_roots,
    plan_move,
    recommend_from_content,
    save_profiles,
)


def _roots(values: list[str]) -> list[Path]:
    return [Path(value).expanduser().resolve() for value in values]


def _write(payload: object) -> None:
    print(json.dumps(payload, ensure_ascii=True))


def _suggestion_payload(path: Path, roots: list[Path], profiles=None) -> dict[str, object]:
    profiles = profiles if profiles is not None else profiles_for_roots(roots)
    content = extract(path)
    suggestion = recommend_from_content(path, roots, content, profiles)
    changes_folder = suggestion.changes_folder
    return {
        **asdict(suggestion),
        "destination": suggestion.destination if changes_folder else str(Path(suggestion.source).parent),
        "summary": content.summary,
        "signals": content.signals,
        "changes_name": suggestion.changes_name,
        "actionable": changes_folder or suggestion.changes_name,
    }


def command_analyze(args: argparse.Namespace) -> int:
    path = Path(args.file).expanduser().resolve()
    if args.review:
        result = _review_payload(path, lambda: _suggestion_payload(path, _roots(args.root))) if path.is_file() else None
        _write(result)
    else:
        if not path.is_file():
            raise FileNotFoundError(path)
        _write(_suggestion_payload(path, _roots(args.root)))
    return 0


def _review_payload(path: Path, analyze, lookup=review_store.handled):
    try:
        pending = review_store.analyze_pending(path, analyze, lookup)
    except FileNotFoundError:
        return None
    if pending is None:
        return None
    stamp, suggestion = pending
    return {**suggestion, "revision": stamp}


def command_scan(args: argparse.Namespace) -> int:
    roots = _roots(args.root)
    profiles = None

    def analyze(path: Path):
        # Scans with no new revisions don't need to load or build a folder index.
        nonlocal profiles
        if profiles is None:
            profiles = profiles_for_roots(roots)
        return _suggestion_payload(path, roots, profiles)

    candidates: dict[Path, int] = {}
    for watched in _roots(args.watch):
        try:
            with os.scandir(watched) as entries:
                for item in entries:
                    if item.name.startswith("."):
                        continue
                    try:
                        info = item.stat()
                    except OSError:
                        continue
                    if stat.S_ISREG(info.st_mode):
                        candidates[Path(item.path)] = info.st_mtime_ns
        except OSError:
            continue
    payload = []
    remaining = max(1, args.limit)
    with review_store.receipt_reader() if args.review else nullcontext() as lookup:
        for path in sorted(candidates, key=candidates.get, reverse=True):
            try:
                suggestion = _review_payload(path, lambda: analyze(path), lookup) if args.review else analyze(path)
                if suggestion is None:
                    # An item kept in another app may still be visible in this window.
                    stamp = review_store.revision(path)
                    if lookup(path, stamp):
                        payload.append({"source": str(path.resolve()), "revision": stamp, "actionable": False})
                    continue
                if args.review or suggestion["actionable"]:
                    payload.append(suggestion)
                remaining -= 1
                if remaining == 0:
                    break
            except OSError:
                continue
    _write(payload)
    return 0


def command_confirm(args: argparse.Namespace) -> int:
    source = Path(args.source).expanduser().resolve()
    suggestion = Suggestion(
        source=str(source),
        destination=str(Path(args.destination).expanduser().resolve()),
        proposed_file_name=args.name,
        reason="由用户在桌面应用中确认",
        confidence=1.0,
        creates_folder=not Path(args.destination).expanduser().exists(),
    )
    if args.revision:
        if args.expected_action:
            # Reject an incompatible action before creating the receipt database.
            # confirm_move checks again while holding the review writer lock.
            plan_move(suggestion, expected_action=args.expected_action)
        target, stamp = review_store.decide(
            source, args.revision, lambda: confirm_move(suggestion, expected_action=args.expected_action))
        _write({"destination": str(target), "revision": stamp})
    else:
        _write({"destination": str(confirm_move(suggestion, expected_action=args.expected_action))})
    return 0


def command_keep(args: argparse.Namespace) -> int:
    source = Path(args.source).expanduser().resolve()
    target, stamp = review_store.decide(source, args.revision)
    _write({"destination": str(target), "revision": stamp})
    return 0


def _ollama_status() -> dict[str, object]:
    import urllib.request

    request = urllib.request.Request("http://127.0.0.1:11434/api/tags")
    try:
        with urllib.request.urlopen(request, timeout=0.8) as response:
            payload = json.loads(response.read().decode("utf-8"))
        return {
            "available": True,
            "models": [item.get("name", "") for item in payload.get("models", [])],
        }
    except (OSError, urllib.error.URLError, ValueError):
        return {"available": False, "models": []}


def command_doctor(_: argparse.Namespace) -> int:
    _write({
        "version": __version__,
        "python": sys.version.split()[0],
        "data_directory": str(data_directory()),
        "pdf": importlib.util.find_spec("pypdf") is not None,
        "ocr": bool(
            importlib.util.find_spec("PIL")
            and importlib.util.find_spec("pytesseract")
            and shutil.which("tesseract")
        ),
        "ollama": _ollama_status(),
    })
    return 0


def command_index(args: argparse.Namespace) -> int:
    profiles = discover_profiles(_roots(args.root))
    target = save_profiles(profiles)
    _write({"folders": len(profiles), "index": str(target)})
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="savepilot-engine")
    sub = parser.add_subparsers(dest="command", required=True)

    analyze = sub.add_parser("analyze")
    analyze.add_argument("--file", required=True)
    analyze.add_argument("--root", action="append", required=True)
    analyze.add_argument("--review", action="store_true")
    analyze.set_defaults(func=command_analyze)

    scan = sub.add_parser("scan")
    scan.add_argument("--watch", action="append", required=True)
    scan.add_argument("--root", action="append", required=True)
    scan.add_argument("--limit", type=int, default=100)
    scan.add_argument("--review", action="store_true")
    scan.set_defaults(func=command_scan)

    confirm = sub.add_parser("confirm")
    confirm.add_argument("--source", required=True)
    confirm.add_argument("--destination", required=True)
    confirm.add_argument("--name", required=True)
    confirm.add_argument("--revision")
    confirm.add_argument("--expected-action", choices=("keep", "rename", "move", "move-and-rename", "organize"))
    confirm.set_defaults(func=command_confirm)

    keep = sub.add_parser("keep")
    keep.add_argument("--source", required=True)
    keep.add_argument("--revision", required=True)
    keep.set_defaults(func=command_keep)

    doctor = sub.add_parser("doctor")
    doctor.set_defaults(func=command_doctor)

    index = sub.add_parser("index")
    index.add_argument("--root", action="append", required=True)
    index.set_defaults(func=command_index)
    return parser


def main(argv: list[str] | None = None) -> int:
    try:
        args = build_parser().parse_args(argv)
        return int(args.func(args))
    except Exception as error:
        print(json.dumps({"error": str(error)}, ensure_ascii=True), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
