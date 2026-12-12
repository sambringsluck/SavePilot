"""Run pre-labeled synthetic destination cases against a baseline and the working tree."""
import argparse
import json
import os
from pathlib import Path
import random
import statistics
import subprocess
import sys
import tempfile


REPO = Path(__file__).resolve().parents[1]
FIXTURES = REPO / "CrossPlatform/tests/fixtures/filing-decisions.json"


def evaluate(base, cases):
    from savepilot.core import FolderProfile, recommend

    decisions = []
    for index, (group, filename, body, expected, *config) in enumerate(cases):
        sample = base / str(index)
        root = sample / "selected"
        inbox = sample / "inbox"
        for folder in (root, inbox):
            folder.mkdir(parents=True, exist_ok=True)
        source = inbox / filename
        source.write_text(body, encoding="utf-8")
        profile_paths = []
        mode = config[0] if config else ""
        if mode == "protectedSubject":
            # Parent has no directly indexed document. Generic homework belongs outside it.
            profile_paths.append(root / "alice-submission" / expected)
        elif mode == "protectedGeneric":
            profile_paths.append(root / "alice-submission" / "experiments")
        elif mode == "foreignSubject":
            profile_paths.append(sample / "other" / expected)
        elif mode == "foreignGeneric":
            profile_paths.append(sample / "other" / "experiments")
        profiles = []
        for folder in profile_paths:
            folder.mkdir(parents=True, exist_ok=True)
            profiles.append(FolderProfile(str(folder), dict.fromkeys(("zircon", "lattice", "annealing", "diffraction"), .5), 3, 1, [".txt"]))
        result = recommend(source, [root], profiles)
        destination = Path(result.destination)
        label = "KEEP" if destination == inbox else Path(os.path.relpath(destination, root)).as_posix()
        decisions.append(dict(group=group, filename=filename, expected=expected, predicted=label,
                              correct=expected == label))
    return decisions


def compare(baseline, candidate):
    assert [r["expected"] for r in baseline] == [r["expected"] for r in candidate]
    differences = [int(new["correct"]) - int(old["correct"]) for old, new in zip(baseline, candidate)]
    # Descriptive paired bootstrap on this fixed diagnostic suite.
    rng = random.Random(1024)
    draws = sorted(statistics.mean(rng.choices(differences, k=len(differences))) for _ in range(5000))
    def metrics(rows):
        actionable = [r for r in rows if r["predicted"] != "KEEP"]
        return dict(total=len(rows), correct=sum(r["correct"] for r in rows),
                    actionable=len(actionable), actionable_correct=sum(r["correct"] for r in actionable),
                    missed_actions=sum(r["predicted"] == "KEEP" and r["expected"] != "KEEP" for r in rows))
    groups = {}
    for group in dict.fromkeys(row["group"] for row in baseline):
        groups[group] = {label:metrics([r for r in rows if r["group"] == group]) for label, rows in (("baseline",baseline),("candidate",candidate))}
    return dict(baseline=metrics(baseline), candidate=metrics(candidate),
                fixed=differences.count(1), regressions=differences.count(-1),
                paired_bootstrap_delta_95=[draws[124], draws[4874]], by_group=groups,
                cases=[dict(**new, baseline=old["predicted"]) for old,new in zip(baseline,candidate)])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="beb8234")
    parser.add_argument("--fixtures", type=Path, default=FIXTURES)
    parser.add_argument("--worker", type=Path)
    args = parser.parse_args()
    if args.worker:
        cases = json.loads(args.fixtures.read_text(encoding="utf-8"))
        print(json.dumps(evaluate(args.worker, cases)))
        return
    with tempfile.TemporaryDirectory() as temp:
        base = Path(temp).resolve()
        baseline = base / "baseline" / "savepilot"
        baseline.mkdir(parents=True)
        for name in ("__init__.py", "core.py"):
            (baseline / name).write_bytes(subprocess.check_output(
                ["git", "show", f"{args.baseline}:CrossPlatform/src/savepilot/{name}"], cwd=REPO))
        runs = []
        for src in (baseline.parent, REPO / "CrossPlatform/src"):
            runs.append(json.loads(subprocess.check_output(
                [sys.executable, __file__, "--worker", str(base / "cases"), "--fixtures", str(args.fixtures)],
                env=dict(os.environ, PYTHONPATH=str(src), PYTHONHASHSEED="0"))))
        print(json.dumps(compare(*runs), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
