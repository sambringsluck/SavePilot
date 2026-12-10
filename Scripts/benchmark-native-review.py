"""Measure built-in AppModel review latency against a Git revision on isolated macOS fixtures.

Requires Swift and the fixture dependencies used by evaluate-file-formats.py.
Each process gets a fresh synthetic home, in-memory preferences, and the same
source/target documents. Timing stops once each review decision and its diagnostics have been published.
"""
import argparse
import json
import os
from pathlib import Path
import runpy
import shutil
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SKIP = {"SavePilotApp", "ReviewView", "SettingsView"}
APP_INIT = """    init() {
        watchedFolders = [WatchedFolder(path: Replay.home.appendingPathComponent("Inbox").path)]
        destinationRoots = [DestinationRoot(path: Replay.home.appendingPathComponent("Archive").path)]
        aiBackend = .builtIn
    }
"""


def isolated_source(name, source, *, keep_activation=False):
    source = source.replace("FileManager.default.homeDirectoryForCurrentUser", "Replay.home")
    source = source.replace("UserDefaults", "ReplayDefaults")
    if name != "AppModel":
        return source
    # Replace startup side effects only. Retain the queue, classification, cold
    # preload, profile persistence, diagnostics, consensus and notification work.
    start = source.index("    init() {")
    end = source.index("    var pendingCount:", start)
    assert source.index("    func checkOllamaSetup() async {", start) < end
    source = source[:start] + APP_INIT + "    func checkOllamaSetup() async {}\n\n" + source[end:]
    source = source.replace("@Published var deepSeekKeySaved = KeychainStore.loadDeepSeekKey() != nil",
                            "@Published var deepSeekKeySaved = false")
    source = source.replace("@Published var accessibilityGranted = SavePanelObserver.accessibilityGranted",
                            "@Published var accessibilityGranted = false")
    for entry in ("enqueueFile", "startInitialAnalysis", "refreshFolderKnowledge"):
        original = "private func " + entry + "("
        assert source.count(original) == 1
        source = source.replace(original, "func " + entry + "(")
    # Record the same decision-ready boundary on both revisions. Earlier
    # versions activated the app here; suppress that UI effect in timed runs.
    diagnostics = source.index("        SavePanelObserver.writeRuntimeDiagnostics(RuntimeDiagnostics(")
    end = source.index("\n        ))", diagnostics) + len("\n        ))")
    source = source[:end] + "\n        Replay.events.append(DispatchTime.now().uptimeNanoseconds)" + source[end:]
    for name in ("processingQueue", "relationshipScanTask"):
        source = source.replace("private var " + name, "var " + name)
    return source if keep_activation else source.replace("NSApp.activate(ignoringOtherApps: true)", "()")


def compile_binaries(build, revision, versions=("baseline", "candidate"), optimization="-O"):
    build.mkdir(parents=True, exist_ok=True)
    for name in versions:
        generated = build / (name + "-src")
        generated.mkdir(exist_ok=True)
        sources = []
        flags = []
        if name == "baseline":
            listing = subprocess.check_output(
                ["git", "ls-tree", "-r", "--name-only", revision, "Sources/SavePilot"], cwd=ROOT, text=True)
            paths = [ROOT / rel for rel in listing.splitlines() if rel.endswith(".swift")]
        else:
            paths = sorted((ROOT / "Sources/SavePilot").glob("*.swift"))
        for path in paths:
            if path.stem in SKIP:
                continue
            content = (path.read_text() if name == "candidate" else
                       subprocess.check_output(["git", "show", f"{revision}:{path.relative_to(ROOT)}"],
                                               cwd=ROOT, text=True))
            if path.stem == "ReviewedFileStore":
                flags.extend(["-D", "REVIEW_RECEIPTS"])
            if path.stem == "Models" and "enum ReviewAction" in content:
                flags += ["-D", "REVIEW_ACTIONS"]
            if path.stem == "Models" and "struct ReviewChoice:" in content:
                flags += ["-D", "REVIEW_CHOICE_PATHS"]
            if path.stem == "AppModel" and "func sourceForSharing(" in content:
                flags += ["-D", "REVIEW_SHARING"]
            if path.stem == "AppModel" and "func useDeepSeekKeyForSession()" in content:
                flags.extend(["-D", "SESSION_CREDENTIALS"])
            target = generated / path.name
            target.write_text(isolated_source(path.stem, content))
            sources.append(target)
        subprocess.run(["swiftc", optimization, "-whole-module-optimization", *flags, *sources,
                        ROOT / "Scripts/native-review-replay.swift", "-o", build / name], check=True)


def fixtures(template):
    helpers = runpy.run_path(str(ROOT / "Scripts/evaluate-file-formats.py"))
    for scenario in ("cold", "warm"):
        home = template / scenario
        inbox = home / "Inbox"
        inbox.mkdir(parents=True)
        for folder, body in (("物理", "AP Physics C workshop mechanics momentum energy force"),
                             ("经济学", "Microeconomics course supply demand market equilibrium"),
                             ("医疗", "Hospital patient diagnosis treatment prescription")):
            dest = home / "Archive" / folder
            dest.mkdir(parents=True)
            for i in range(2):
                (dest / f"reference{i}.txt").write_text(body)
        if scenario == "cold":
            docs = [helpers["CASES"][0], helpers["CASES"][2], helpers["CASES"][3], helpers["CASES"][6]]
            docs[0] = ("hw3", "txt", "物理", docs[0][3])
            for i, (stem, kind, _, body) in enumerate(docs):
                path = helpers["create"](stem, kind, body, inbox)
                os.utime(path, (1_700_000_000 + i, 1_700_000_000 + i))
        else:
            (inbox / "primer.txt").write_text("Bring four sheets of paper on Monday.")
            (inbox / "hw3.txt").write_text("AP Physics C Mechanics homework 3: force, energy, momentum.")


def replay(build, pairs, template):
    fixtures(template)
    results = {}
    for case in ("warm", "cold"):
        data = {"baseline": [], "candidate": []}
        for iteration in range(pairs):
            order = list(data) if iteration % 2 == 0 else list(reversed(data))
            for version in order:
                with tempfile.TemporaryDirectory() as temp:
                    home = Path(temp) / "synthetic-home"
                    shutil.copytree(template / case, home)
                    if case == "warm":
                        for path in (home / "Inbox").iterdir():
                            path.touch()
                    output = subprocess.check_output([build / version, home, case], timeout=120)
                    data[version].append(json.loads(output))
        expected = ({"primer.txt": "Inbox", "hw3.txt": "Archive/物理"} if case == "warm" else
                    {"hw3.txt": "Archive/物理", "page-c.pdf": "Archive/经济学",
                     "scan004.pdf": "Archive/医疗", "form007.docx": "Archive/合同与法律"})
        summary = {"expected_destinations": expected}
        for version, samples in data.items():
            first = [s["review_ms"][0] for s in samples]
            last = [s["review_ms"][-1] for s in samples]
            by_file = [{row["file"]: row["destination"] for row in sample["decisions"]} for sample in samples]
            if any(set(found) != set(expected) for found in by_file):
                raise RuntimeError(f"{version}/{case}: missing or extra suggestion")
            summary[version] = dict(first_median_ms=statistics.median(first),
                                    all_median_ms=statistics.median(last), raw=samples,
                                    correct_counts=[sum(found[f] == path for f, path in expected.items())
                                                    for found in by_file])
        summary["matching_decisions"] = [
            a["decisions"] == b["decisions"] for a, b in zip(data["baseline"], data["candidate"])
        ]
        results[case] = summary
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="beb8234")
    parser.add_argument("--pairs", type=int, default=7)
    parser.add_argument("--credentials-only", action="store_true", help="Run the candidate-only offline key lifecycle test.")
    parser.add_argument("--actions-only", action="store_true", help="Run the candidate-only review operation and undo tests.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--build-only", type=Path)
    mode.add_argument("--use-built", type=Path)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("--pairs must be positive")
    with tempfile.TemporaryDirectory() as temp:
        tmp = Path(temp)
        build = (args.build_only or args.use_built or tmp / "build").resolve()
        if not args.use_built:
            if args.credentials_only or args.actions_only:
                compile_binaries(build, args.baseline, ("candidate",), optimization="-Onone")
            else:
                compile_binaries(build, args.baseline)
        if args.actions_only:
            subprocess.run([build / "candidate", tmp, "review-actions"], check=True)
            receipts = tmp / "receipt-restart"
            for scenario in ("receipt-seed", "receipt-startup", "receipt-restart"):
                subprocess.run([build / "candidate", receipts, scenario], timeout=120, check=True)
        elif args.credentials_only:
            subprocess.run([build / "candidate", tmp, "credential"], check=True)
        elif not args.build_only:
            print(json.dumps(replay(build, args.pairs, tmp / "fixture"), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
