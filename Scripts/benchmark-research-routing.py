"""Replay synthetic research PDFs through two native SavePilot builds on macOS.

Requires Swift and PyMuPDF. Each case uses a new temporary home and the built-in
offline backend. Use --output PATH for machine-readable paired decisions.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import tempfile

import pymupdf

SCRIPTS = Path(__file__).resolve().parent
REPO = SCRIPTS.parent
COLD = ("research-a", "research-short", "research-d", "stats-course", "stats-report",
        "neutral-final", "ordinary-study", "nonstats-sampling")
AFTER_TRAINING = ("research-d", "research-e", "stats-course", "stats-report", "neutral-final", "ordinary-study")
CONTROL_TARGETS = {"stats-course": "AP统计", "stats-report": "AP统计", "neutral-final": "KEEP",
                   "nonstats-sampling": "KEEP", "ordinary-study": "AP Biology"}


def generate_pdfs(directory):
    directory.mkdir()
    cases = json.loads((SCRIPTS / "research-routing-cases.json").read_text(encoding="utf-8"))
    docs = {key: (name, [cases["research"][0], opening, *cases["research"][1:]])
            for key, name, opening in cases["variants"]}
    docs.update(cases["controls"])
    manifest = []
    for key, (name, lines) in docs.items():
        path = directory / (name + ".pdf")
        with pymupdf.open() as pdf:
            for index in range(32):
                page = pdf.new_page(width=700, height=430)
                page.insert_textbox((42, 33, 656, 110), lines[0], fontsize=18)
                body = [lines[1 + offset % (len(lines) - 1)] for offset in (index, index + 1)]
                page.insert_textbox((42, 155, 656, 300), "\n".join(body), fontsize=13)
                page.insert_text((42, 397), str(index + 1), fontsize=12)
            pdf.set_metadata({"title": lines[0], "subject": lines[1], "author": "Synthetic fixture team",
                              "creator": "Synthetic slide generator"})
            pdf.save(path, no_new_id=True)
        manifest.append({"key": key, "name": path.name, "sha256": hashlib.sha256(path.read_bytes()).hexdigest()})
    (directory / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    return manifest


def build(revision, directory):
    helpers = runpy.run_path(str(SCRIPTS / "benchmark-native-review.py"))
    directory.mkdir()

    def source(path):
        if revision is None:
            return (REPO / path).read_text(encoding="utf-8")
        return subprocess.check_output(["git", "show", f"{revision}:{path}"], cwd=REPO).decode()

    if revision is None:
        paths = [p.relative_to(REPO) for p in (REPO / "Sources/SavePilot").glob("*.swift")]
    else:
        paths = [Path(p) for p in subprocess.check_output(
            ["git", "ls-tree", "-r", "--name-only", revision, "Sources/SavePilot"], cwd=REPO, text=True
        ).splitlines()]
    digest = hashlib.sha256()
    swift_files = []
    for path in sorted(paths):
        if path.suffix != ".swift" or path.stem in helpers["SKIP"]:
            continue
        original = source(path)
        digest.update((str(path) + "\0" + original + "\0").encode())
        text = helpers["isolated_source"](path.stem, original)
        if path.stem == "AppModel":
            text = text.replace("private var folderKnowledgeProfiles", "var folderKnowledgeProfiles")
        generated = directory / path.name
        generated.write_text(text, encoding="utf-8")
        swift_files.append(generated)
    support = directory / "Replay.swift"
    support.write_text(source("Scripts/native-review-replay.swift").split("@main", 1)[0], encoding="utf-8")
    binary = directory / "evaluate"
    subprocess.run(["swiftc", "-Onone", "-j", "4", *swift_files, support,
                    SCRIPTS / "research-routing-replay.swift", "-o", binary], check=True)
    return binary, digest.hexdigest()


def scenarios():
    for layout in ("project", "no-project"):
        for corrections in (0, 1, 3):
            for key in COLD if corrections == 0 else AFTER_TRAINING:
                yield "filing", layout, corrections, key
    for suite in ("memory", "upgrade"):
        for corrections in (1, 3):
            for key in AFTER_TRAINING:
                yield suite, "no-project", corrections, key


def expected(suite, layout, corrections, key):
    if key in CONTROL_TARGETS:
        return [CONTROL_TARGETS[key]]
    if suite != "filing":
        return ["Cedar Folio"]
    if layout == "no-project" and corrections == 0:
        return ["KEEP", "Aster Award"]
    return ["Aster Award"]


def evaluate(case, binaries, fixtures):
    suite, layout, corrections, key = case
    targets = expected(*case)
    result = {"suite": suite, "layout": layout, "corrections": corrections, "case": key, "accepted": targets}
    for version in (("candidate",) if suite == "upgrade" else ("baseline", "candidate")):
        with tempfile.TemporaryDirectory() as home:
            args = [Path(home).resolve(), fixtures, layout, str(corrections), key,
                    "indexed" if suite == "filing" else "memory"]
            if suite == "upgrade":
                # Preserve actual paths and processed files. Transfer only the original preference bytes.
                subprocess.run([binaries["baseline"], *args, "export"], check=True, timeout=180)
            data = subprocess.check_output([binaries[version], *args, "import" if suite == "upgrade" else "normal"],
                                           timeout=180)
            decision = json.loads(data)
            decision["correct"] = decision["target"] in targets
            result[version] = decision
    return result


def summarize(rows):
    summaries = {}
    for suite in ("filing", "memory", "upgrade"):
        subset = [r for r in rows if r["suite"] == suite]
        summary = {"total": len(subset)}
        for version in ("baseline", "candidate"):
            decisions = [r[version] for r in subset if version in r]
            if decisions:
                summary[version + "_correct"] = sum(d["correct"] for d in decisions)
        if suite != "upgrade":
            summary["fixed"] = sum(not r["baseline"]["correct"] and r["candidate"]["correct"] for r in subset)
            summary["regressed"] = sum(r["baseline"]["correct"] and not r["candidate"]["correct"] for r in subset)
        summaries[suite] = summary
    return summaries


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="v1.2.0-preview.15")
    parser.add_argument("--candidate", help="Git revision; defaults to the working tree")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        scratch = Path(temp).resolve()
        fixtures = scratch / "fixtures"
        manifest = generate_pdfs(fixtures)
        binaries, revisions = {}, {}
        for label, revision in (("baseline", args.baseline), ("candidate", args.candidate)):
            binaries[label], digest = build(revision, scratch / label)
            revisions[label] = {"revision": revision or "working tree", "source_sha256": digest}
        with ThreadPoolExecutor(max(1, args.jobs)) as pool:
            rows = list(pool.map(lambda case: evaluate(case, binaries, fixtures), scenarios()))
    data = {"revisions": revisions, "fixture_pdfs": manifest,
            "description": "Repeated synthetic scenarios with overlapping documents; suite totals are separate. "
                           "Cedar Folio tests memory with no folder index. Upgrade imports real baseline preference "
                           "bytes in a new process. AP statistics is the only statistics destination in this layout.",
            "summary": summarize(rows), "cases": rows}
    encoded = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.write_text(encoded, encoding="utf-8")
        print(json.dumps(data["summary"], ensure_ascii=False))
    else:
        print(encoded, end="")


if __name__ == "__main__":
    main()
