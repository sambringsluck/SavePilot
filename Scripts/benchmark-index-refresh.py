"""Compare native folder index refresh in optimized Swift builds on a temporary corpus."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ("Models", "AcademicSubjectClassifier", "MarkdownContentNormalizer", "AdvancedExtractors",
           "ContentExtractor", "FolderMonitor", "EvidenceRanker", "FolderKnowledgeIndex")


def compile_runner(directory, revision=None):
    files = []
    for name in SOURCES:
        rel = Path("Sources", "SavePilot", name + ".swift")
        if revision is None:
            files.append(ROOT / rel)
        else:
            local = directory / rel.name
            local.write_bytes(subprocess.check_output(["git", "show", f"{revision}:{rel}"], cwd=ROOT))
            files.append(local)
    target = directory / ("baseline" if revision else "candidate")
    flags = ["-D", "BASELINE"] if revision else []
    subprocess.run(["swiftc", "-O", *flags, *files, ROOT / "Scripts/index-refresh-eval.swift", "-o", target],
                   check=True)
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="beb8234")
    parser.add_argument("--pairs", type=int, default=9)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("--pairs must be positive")
    with tempfile.TemporaryDirectory() as temp:
        directory = Path(temp)
        programs = {"baseline": compile_runner(directory, args.baseline), "candidate": compile_runner(directory)}
        samples = {name: [] for name in programs}
        for pair in range(args.pairs):
            order = list(programs) if pair % 2 == 0 else list(reversed(programs))
            for name in order:
                output = subprocess.check_output([programs[name]], text=True)
                samples[name].append(list(map(float, output.strip().split())))
    print(json.dumps({"seconds": ["cold", "unchanged", "one_folder_changed"], "raw": samples,
                      "medians": {name: list(map(statistics.median, zip(*rows))) for name, rows in samples.items()}},
                     indent=2))


if __name__ == "__main__":
    main()
