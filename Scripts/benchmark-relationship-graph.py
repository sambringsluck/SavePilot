"""Build both revisions with swiftc -O; verify decisions and print raw paired results."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="beb8234")
    parser.add_argument("--count", type=int, default=24)
    parser.add_argument("--repeats", type=int, default=7)
    parser.add_argument("--append-only", action="store_true", help="Only measure cold prefix and final insertion.")
    args = parser.parse_args()
    if args.repeats < 1 or args.count < 8:
        parser.error("Use at least one repetition and eight files.")
    root = Path(__file__).resolve().parents[1]
    sources = ["Models.swift", "AcademicSubjectClassifier.swift", "DocumentRelationshipEngine.swift"]
    with tempfile.TemporaryDirectory() as temp:
        tmp = Path(temp)
        for version in ("baseline", "candidate"):
            files = [root / "Sources" / "SavePilot" / name for name in sources]
            flags = ["-D", "GRAPH_CACHE"]
            if version == "baseline":
                for src in files:
                    spec = f"{args.baseline}:{src.relative_to(root)}"
                    (tmp / src.name).write_bytes(subprocess.check_output(["git", "show", spec], cwd=root))
                files = [tmp / name for name in sources]
                flags = []
            subprocess.run(["swiftc", "-O", *flags, *files, root / "Scripts" / "graph-benchmark.swift",
                            "-o", tmp / version], check=True)

        runs = {"baseline": [], "candidate": []}
        for iteration in range(args.repeats):
            order = list(runs) if iteration % 2 == 0 else list(reversed(runs))
            for version in order:
                options = ["--append-only"] if args.append_only else []
                raw = subprocess.check_output([tmp / version, str(args.count), *options])
                runs[version].append(json.loads(raw))
            assert runs["baseline"][-1]["outcomes"] == runs["candidate"][-1]["outcomes"], "Decision drift"
        for version, samples in runs.items():
            first = samples[0]
            print(version)
            for stage in first["ms"]:
                values = [sample["ms"][stage] for sample in samples]
                print(f"{stage}: median={statistics.median(values):.3f} ms, "
                      f"pairs={first['pairs'][stage]}, raw_ms={values}")
        print(f"Matched every destination, confidence, folder creation flag and filename in {args.repeats} paired runs.")


if __name__ == "__main__":
    main()
