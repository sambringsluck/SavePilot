"""Paired on-disk fixture replay on macOS. Fixture generation needs PyMuPDF and python-docx."""
import argparse
import json
import re
from pathlib import Path
import subprocess
import tempfile

import pymupdf
from docx import Document
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
# Distinct documents and labels fixed before the first replay. Generic titles avoid label leakage.
CASES = [
    ("handout-a", "pdf", "物理", "AP Physics C workshop. Explain how momentum and energy vary during elastic collisions."),
    ("notes-b", "pdf", "KEEP", "Please bring the materials next week. Use the same format as last time."),
    ("page-c", "pdf", "经济学", "Microeconomics problem set. Derive demand elasticity and equilibrium after a supply shock."),
    ("scan004", "scan", "医疗", "Patient discharge instructions. Hospital follow-up for diagnosis and treatment. Bring the prescription."),
    ("scan005", "scan", "历史", "World History seminar. Compare the ancient empire with the medieval dynasty and its revolution."),
    ("scan006", "scan", "KEEP", "Revision 4. Bring the spare sheets to the upstairs desk on Thursday."),
    ("form007", "docx", "合同与法律", "Services agreement. Both parties accept this contract. Signature of the contractor and governing law."),
    ("hw008", "docx", "数学", "Linear algebra. Study eigenvalues of matrices, linear maps and vector spaces. Prove the theorem."),
    ("notes009", "docx", "KEEP", "The reviewer will send the revised attachment. Please check the spelling of the heading."),
    ("img010", "png", "旅行", "Travel itinerary. Flight reservation and hotel booking confirmation for the return journey."),
    ("img011", "png", "物理", "Mechanics lab. Measure force and momentum, then compare the kinetic energy of two carts."),
    ("img012", "png", "统计", "Statistics worksheet. Compare variance and probability distributions in a sample. Test a hypothesis."),
    ("memo013", "txt", "收据", "Payment receipt. We received your payment. Total paid: 58 dollars. Invoice number 7."),
    ("draft014", "txt", "生物", "Biology field notes. Study cell biology, evolution and ecology in the river sample."),
    ("scan015", "txt", "KEEP", "Write three sentences on paper. Put a date in the top left corner."),
    ("doc016", "docx", "计算机", "Computer science lab. Write an algorithm and test the database index using a programming language."),
]
SOURCES = ("Models", "AcademicSubjectClassifier", "FileNameSuggester", "MarkdownContentNormalizer",
           "AdvancedExtractors", "ContentExtractor", "FolderMonitor", "SuggestionEngine", "LearningStore")


def create(stem, kind, body, inbox):
    output = inbox / (stem + (".pdf" if kind == "scan" else "." + kind))
    if kind == "docx":
        doc = Document()
        doc.add_paragraph(body)
        doc.save(output)
    elif kind == "txt":
        output.write_text(body, encoding="utf-8")
    else:
        with pymupdf.open() as doc:
            page = doc.new_page()
            assert page.insert_textbox(pymupdf.Rect(42, 42, 545, 760), body, fontsize=18) > 0
            if kind == "pdf":
                doc.save(output)
            elif kind == "png":
                page.get_pixmap(matrix=pymupdf.Matrix(2, 2)).save(output)
            else:
                with pymupdf.open() as scanned:
                    scanned.new_page().insert_image(page.rect, pixmap=page.get_pixmap(matrix=pymupdf.Matrix(2, 2)))
                    scanned.save(output)
    return output


def ocr_cases(inbox):
    # Hold the document and its correct purpose fixed, varying only image resolution.
    selected = [CASES[i] for i in (0, 3, 5, 6, 9, 11)]
    fixtures = []
    for i, (_, _, expected, body) in enumerate(selected):
        original = create(f"source{i}", "png", body, inbox)
        with Image.open(original) as image:
            for label, scale in (("original", 1.0), ("small", .28), ("tiny", .10)):
                file = inbox / f"scan{i}-{label}.png"
                size = tuple(max(1, round(d * scale)) for d in image.size)
                image.resize(size, Image.Resampling.LANCZOS).resize(image.size, Image.Resampling.BILINEAR).save(file)
                fixtures.append((file, label, expected, body))
    return fixtures


def word_recovery(body, extracted):
    words = set(re.findall(r"[a-z]{4,}", body.lower()))
    return round(len(words.intersection(re.findall(r"[a-z]+", extracted.lower()))) / len(words), 3)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="beb8234")
    parser.add_argument("--ocr-stress", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        tmp = Path(temp)
        root, inbox = tmp / "Archive", tmp / "Inbox"
        inbox.mkdir()
        for folder in set(c[2] for c in CASES) - {"KEEP"}:
            (root / folder).mkdir(parents=True)
        fixtures = (ocr_cases(inbox) if args.ocr_stress else
                    [(create(stem, kind, body, inbox), kind, expected, body) for stem, kind, expected, body in CASES])
        files = [row[0] for row in fixtures]
        outputs = {}
        for version in ("baseline", "candidate"):
            src = []
            for name in SOURCES:
                path = Path("Sources", "SavePilot", name + ".swift")
                if version == "baseline":
                    target = tmp / path.name
                    target.write_bytes(subprocess.check_output(["git", "show", f"{args.baseline}:{path}"], cwd=ROOT))
                else:
                    target = ROOT / path
                src.append(target)
            exe = tmp / version
            subprocess.run(["swiftc", "-O", *src, ROOT / "Scripts/file-format-eval.swift", "-o", exe], check=True)
            out = subprocess.check_output([exe, root, *files], text=True)
            outputs[version] = [json.loads(row) for row in out.splitlines()]
        results = []
        for i, (_, kind, expected, body) in enumerate(fixtures):
            before, after = outputs["baseline"][i], outputs["candidate"][i]
            assert before[0] == after[0] == files[i].name
            results.append(dict(file=after[0], kind=kind, expected=expected, baseline=before[1], candidate=after[1],
                                baseline_name=before[2], candidate_name=after[2], signals=after[3],
                                baseline_word_recovery=word_recovery(body, before[5]),
                                candidate_word_recovery=word_recovery(body, after[5])))
        print(json.dumps(results, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
