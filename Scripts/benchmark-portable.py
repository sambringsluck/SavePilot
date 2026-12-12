"""Compare the desktop bridge at a Git revision with the working tree.

Run python3 Scripts/benchmark-portable.py from any directory. Each sample uses
a fresh Python process, a shared, prebuilt folder index, and OS-warm files.
Timings cover bridge command parsing through JSON production. A separate pass
counts text reads without instrumenting the timed runs.
"""
import argparse
from contextlib import ExitStack, redirect_stdout
from hashlib import sha256
from io import StringIO
import json
import math
import os
from pathlib import Path
import platform
import random
import statistics
import subprocess
import sys
import tempfile
import time
from unittest.mock import patch
import zipfile


REPO = Path(__file__).resolve().parents[1]


def prepare(base, size_mb):
    watch, archive = base / "watch", base / "archive"
    watch.mkdir()
    archive.mkdir()
    for i in range(60):
        name = f"project{i}"
        folder = archive / name
        folder.mkdir()
        for j in range(2):
            (folder / f"specification{j}.txt").write_text(f"{name} alignment calibration experiment")
    ordinary = watch / "hw3.txt"
    ordinary.write_text("AP Physics C Mechanics homework 3: force energy and momentum")
    for i in range(8):
        (watch / f"design-{i}.md").write_text(f"# project{i}\nAlignment calibration experiment.")
    with zipfile.ZipFile(watch / "notes.docx", "w") as archive_file:
        archive_file.writestr("word/document.xml", "<document>meeting client proposal</document>")
    large = base / "logfile.log"
    block = (b"Calibration trace with simulated timestamps and values.\n" * 20000)[:1_000_000]
    with large.open("wb") as stream:
        for _ in range(size_mb):
            stream.write(block)
    from savepilot import core
    core.data_directory = lambda: base / "index"
    core.save_profiles(core.discover_profiles([archive]))


def worker(base, case, count):
    from savepilot import core, desktop_bridge
    core.data_directory = lambda: base / "index"
    root, watch = base / "archive", base / "watch"
    cases = {
        "ordinary": ["analyze", "--file", str(watch / "hw3.txt")],
        "batch": ["scan", "--watch", str(watch), "--limit", "10"],
        "large": ["analyze", "--file", str(base / "logfile.log")],
    }
    output = StringIO()
    metrics = {"text_bytes": 0, "source_extractions": 0}
    original_open = Path.open
    original_extract = core.extract

    def counted_extract(path):
        metrics["source_extractions"] += 1
        return original_extract(path)

    def counted_open(path, *args, **kwargs):
        stream = original_open(path, *args, **kwargs)
        mode = args[0] if args else kwargs.get("mode", "r")
        if mode == "rb" and path.suffix in core.TEXT_EXTENSIONS:
            read = stream.read

            def counted_read(*args):
                data = read(*args)
                metrics["text_bytes"] += len(data)
                return data

            stream.read = counted_read
        return stream

    with ExitStack() as context:
        if count:
            context.enter_context(patch.object(Path, "open", counted_open))
            context.enter_context(patch.object(core, "extract", counted_extract))
            context.enter_context(patch.object(desktop_bridge, "extract", counted_extract))
        start = time.perf_counter_ns()
        with redirect_stdout(output):
            status = desktop_bridge.main(cases[case] + ["--root", str(root)])
        elapsed = (time.perf_counter_ns() - start) / 1e6
    if status:
        raise RuntimeError(f"bridge exited with status {status}")
    value = json.loads(output.getvalue())
    payload = json.dumps(value, sort_keys=True, ensure_ascii=False)
    # This one English homework fixture has a deliberately translated filename.
    # Require the known old or new spelling and compare every other field verbatim.
    homework_name = None
    for item in value if isinstance(value, list) else [value]:
        if Path(item["source"]).name == "hw3.txt":
            homework_name = item["proposed_file_name"]
            if homework_name not in ("AP物理C_力学_作业3.txt", "AP Physics C_Mechanics_Homework 3.txt"):
                raise ValueError(f"Unexpected homework name: {homework_name}")
            item["proposed_file_name"] = "HOMEWORK_NAME"
    comparable = json.dumps(value, sort_keys=True, ensure_ascii=False)
    peak = None
    if sys.platform != "win32":
        import resource
        rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        peak = rss / (2**20 if sys.platform == "darwin" else 1024)
    return dict(ms=elapsed, peak_process_mib=peak, payload_sha256=sha256(payload.encode()).hexdigest(),
                comparable_sha256=sha256(comparable.encode()).hexdigest(), homework_name=homework_name,
                counters=metrics if count else None)


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="beb8234")
    parser.add_argument("--rounds", default=21, type=int)
    parser.add_argument("--large-mb", default=400, type=int)
    parser.add_argument("--worker", nargs=2, metavar=("FIXTURE_DIR", "CASE"))
    parser.add_argument("--count", action="store_true")
    args = parser.parse_args()
    if args.worker:
        print(json.dumps(worker(Path(args.worker[0]), args.worker[1], args.count)))
        return
    if args.rounds < 2 or args.large_mb < 1:
        parser.error("Use at least two rounds and one MB.")
    with tempfile.TemporaryDirectory() as temp:
        base = Path(temp).resolve()
        baseline = base / "baseline" / "savepilot"
        baseline.mkdir(parents=True)
        package = "CrossPlatform/src/savepilot"
        files = subprocess.check_output(
            ["git", "ls-tree", "--name-only", args.baseline + ":" + package], cwd=REPO, text=True
        ).splitlines()
        for name in files:
            if name.endswith(".py"):
                ref = f"{args.baseline}:{package}/{name}"
                (baseline / name).write_bytes(subprocess.check_output(["git", "show", ref], cwd=REPO))
        candidate = REPO / "CrossPlatform/src"
        sys.path.insert(0, str(candidate))
        prepare(base, args.large_mb)
        rng = random.Random(704)
        results = {}
        for case in ("ordinary", "batch", "large"):
            versions = {"baseline": baseline.parent, "candidate": candidate}
            measured = {key: [] for key in versions}
            counters = {}
            fingerprints = set()
            names = {key: set() for key in versions}
            for round_num in range(-1, args.rounds):
                order = list(versions)
                rng.shuffle(order)
                for key in order:
                    command = [sys.executable, __file__, "--worker", str(base), case]
                    if round_num == -1:
                        command.append("--count")
                    environment = dict(os.environ, PYTHONPATH=str(versions[key]), PYTHONHASHSEED="0")
                    sample = json.loads(subprocess.check_output(command, env=environment))
                    fingerprints.add(sample["comparable_sha256"])
                    names[key].add(sample["homework_name"])
                    if round_num == -1:
                        counters[key] = sample["counters"]
                    else:
                        measured[key].append(sample)
            if len(fingerprints) != 1 or any(len(spellings) != 1 for spellings in names.values()):
                raise RuntimeError(f"{case}: output differs between versions or rounds")
            summary = {}
            for key, samples in measured.items():
                values = [s["ms"] for s in samples]
                rss = [s["peak_process_mib"] for s in samples if s["peak_process_mib"] is not None]
                summary[key] = dict(p50_ms=statistics.median(values),
                                    p95_ms=sorted(values)[math.ceil(.95 * len(values)) - 1],
                                    median_peak_process_mib=statistics.median(rss) if rss else None,
                                    samples_ms=values, **counters[key])
            pairs = list(zip(summary["baseline"]["samples_ms"], summary["candidate"]["samples_ms"]))
            bootstrap = random.Random(705)
            ratios = []
            for _ in range(5000):
                resampled = bootstrap.choices(pairs, k=len(pairs))
                before, after = zip(*resampled)
                ratios.append(statistics.median(before) / statistics.median(after))
            ratios.sort()
            summary["p50_speedup"] = summary["baseline"]["p50_ms"] / summary["candidate"]["p50_ms"]
            summary["paired_bootstrap_speedup_95"] = [ratios[124], ratios[4874]]
            summary["homework_names"] = {key: spellings.pop() for key, spellings in names.items()}
            results[case] = summary
        print(json.dumps(dict(baseline=args.baseline, rounds=args.rounds, large_mb=args.large_mb,
                              platform=platform.platform(), python=sys.version, results=results), indent=2))


if __name__ == "__main__":
    run()
