"""Portable bridge scaling and repeat scans, using only generated data.

Run from the repository root with Python 3.10+ and local history for both refs.
The process metric includes Python startup, imports, bridge, stdout and exit.
The bridge metric starts at main() and ends on return, including JSON output.
Neither covers packaged UI or fixture preparation.
"""
import argparse
import json
import math
import os
from pathlib import Path
import platform
import random
import runpy
import statistics
import subprocess
import sys
import tempfile
import time


# (folder profiles, watched files, review mode, already handled, saved index)
CASES = {
    "batch_120": (120, 10, False, False, True),
    "review_60": (60, 10, True, False, True),
    "review_500": (500, 100, True, False, True),
    "handled_60": (60, 10, True, True, True),
    "handled_no_index_60": (60, 10, True, True, False),
}

WORKER = """
from pathlib import Path
import sys, time
from savepilot import core, desktop_bridge
base = Path(sys.argv[1])
core.data_directory = lambda: base / "index"
if sys.argv[2] == "count":
    load = getattr(desktop_bridge, "_profiles_for_roots", None) or core.profiles_for_roots
    print(len(load([base / "archive"])))
else:
    start = time.perf_counter_ns()
    status = desktop_bridge.main(sys.argv[2:])
    elapsed = time.perf_counter_ns() - start
    if status:
        raise SystemExit(status)
    print(elapsed)
"""


def git_sources(repo, target, ref):
    folder = target / "savepilot"
    folder.mkdir(parents=True)
    package = "CrossPlatform/src/savepilot"
    files = subprocess.check_output(
        ["git", "ls-tree", "--name-only", f"{ref}:{package}"], cwd=repo, text=True
    ).splitlines()
    for name in files:
        if name.endswith(".py"):
            (folder / name).write_bytes(subprocess.check_output(
                ["git", "show", f"{ref}:{package}/{name}"], cwd=repo
            ))


def prepare(repo, base, folders, files, review, handled, indexed):
    from savepilot import core, review_store

    base.mkdir()
    runpy.run_path(str(repo / "Scripts/benchmark-portable.py"))["prepare"](base, 1)
    archive = base / "archive"
    watch = base / "watch"

    def body(i):
        return f"project{i} customer{i} optics{i} workflow{i} calibration{i} experiment{i}"

    for i in range(60, folders):
        folder = archive / f"project{i}"
        folder.mkdir()
        for j in range(2):
            (folder / f"specification{j}.txt").write_text(body(i))
    for i in range(60, 60 + files - 10):
        (watch / f"analysis{i}.txt").write_text(body(i))

    profiles = core.discover_profiles([archive])
    if len(profiles) != folders or any(p.sampled_files != 2 for p in profiles):
        raise RuntimeError("The generated index must contain two samples per folder")
    index = core.save_profiles(profiles)
    if not indexed:
        index.unlink()
    if handled:
        for path in watch.iterdir():
            review_store.decide(path, review_store.revision(path))


def validate(value, files, handled):
    if len(value) != files:
        raise RuntimeError("Unexpected number of files")
    for row in value:
        if handled:
            if row["actionable"] or set(row) != {"source", "revision", "actionable"}:
                raise RuntimeError("A handled revision was requeued")
        elif Path(row["source"]).name == "hw3.txt":
            if row["proposed_file_name"] not in ("AP物理C_力学_作业3.txt", "AP Physics C_Mechanics_Homework 3.txt"):
                raise RuntimeError("Unexpected proposed name for hw3.txt")
            row["proposed_file_name"] = "HOMEWORK_NAME"
    return value


def summarize(series):
    result = {}
    for key, ms in series.items():
        result[key] = dict(p50_ms=round(statistics.median(ms), 3),
                           p95_ms=round(sorted(ms)[math.ceil(.95 * len(ms)) - 1], 3),
                           samples_ms=[round(value, 3) for value in ms])
        if key == "candidate":
            continue
        rng = random.Random(170313)
        pairs = list(zip(ms, series["candidate"]))
        ratios = []
        for _ in range(5000):
            before, after = zip(*rng.choices(pairs, k=len(pairs)))
            ratios.append(statistics.median(before) / statistics.median(after))
        ratios.sort()
        result[key]["p50_speedup"] = round(statistics.median(ms) / statistics.median(series["candidate"]), 3)
        result[key]["paired_bootstrap_speedup_95"] = [round(ratios[i], 3) for i in (124, 4874)]
    return result


def compare(base, paths, rounds, folders, files, review, handled, indexed):
    versions = {key: dict(os.environ, PYTHONPATH=str(path), PYTHONHASHSEED="0")
                for key, path in paths.items() if not review or key != "beb8234"}
    cmd = [sys.executable, "-c", WORKER, str(base)]
    for env in versions.values():
        count = int(subprocess.check_output([*cmd, "count"], cwd=base, env=env))
        if count != folders:
            raise RuntimeError(f"Loaded {count} of {folders} profiles")
    cmd += ["scan", "--watch", str(base / "watch"), "--root", str(base / "archive"), "--limit", str(files)]
    if review:
        cmd.append("--review")
    bridge = {key: [] for key in versions}
    process = {key: [] for key in versions}
    exact = {}
    reference = None
    rng = random.Random(170312)
    for n in range(-1, rounds):
        order = list(versions)
        rng.shuffle(order)
        for key in order:
            start = time.perf_counter_ns()
            output = subprocess.check_output(cmd, cwd=base, env=versions[key])
            duration = (time.perf_counter_ns() - start) / 1e6
            raw, elapsed = output.rstrip().rsplit(b"\n", 1)
            value = json.loads(raw)
            normalized = validate([row.copy() for row in value], files, handled)
            if reference is None:
                reference = normalized
            if normalized != reference or value != exact.setdefault(key, value):
                raise RuntimeError(f"Output mismatch for {key}")
            if n >= 0:
                bridge[key].append(int(elapsed) / 1e6)
                process[key].append(duration)
    if exact["1c5d959"] != exact["candidate"]:
        raise RuntimeError("The prior preview and candidate must match field for field")
    return dict(folder_count_verified=folders, files=files, review=review, handled=handled, indexed=indexed,
                prior_preview_exact_match=True, bridge=summarize(bridge), process=summarize(process))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=11)
    parser.add_argument("--cases", nargs="+", choices=CASES, default=list(CASES))
    args = parser.parse_args()
    if args.rounds < 2:
        parser.error("Use at least two rounds")
    repo = Path.cwd().resolve()
    src = repo / "CrossPlatform/src"
    sys.path.insert(0, str(src))
    results = {}
    with tempfile.TemporaryDirectory() as temp:
        base = Path(temp).resolve()
        paths = {ref: base / ref for ref in ("beb8234", "1c5d959")}
        for ref, path in paths.items():
            git_sources(repo, path, ref)
        paths["candidate"] = src
        for name in args.cases:
            prepare(repo, base / name, *CASES[name])
            results[name] = compare(base / name, paths, args.rounds, *CASES[name])
    print(json.dumps(dict(rounds=args.rounds, warmups=1, python=platform.python_version(),
                          platform=platform.platform(), results=results), indent=2))


if __name__ == "__main__":
    main()
