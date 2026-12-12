from __future__ import annotations

import json
import tempfile
import unittest
from contextlib import redirect_stdout
from io import BytesIO, StringIO
from pathlib import Path
from unittest.mock import patch

from savepilot.core import (
    ExtractedContent,
    FolderProfile,
    classify_subject,
    confirm_move,
    document_relationship,
    extract,
    recommend,
    suggest_filename,
)
from savepilot.desktop_bridge import main as desktop_main


class SavePilotCoreTests(unittest.TestCase):

    def test_subject_taxonomy_is_not_classified_as_physics(self):
        body = (
            "SavePilot supports physics mechanics force momentum, mathematics calculus matrix, "
            "economics supply demand, chemistry molecule reaction, biology cell genetics."
        )
        self.assertIsNone(classify_subject("README", body))

    def test_large_markdown_uses_stratified_content_for_classification(self):
        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary) / "questions.md"
            source.write_text(
                "# 题库\n" + "通用练习题与解答。" * 18_000
                + "\n## 宏观经济学\n市场 供给 需求 通货膨胀 GDP 弹性 均衡 微观经济 宏观经济",
                encoding="utf-8",
            )
            content = extract(source)
            self.assertIn("layered long-text sample", content.signals)
            self.assertIn("宏观经济学", content.text)
            self.assertEqual(classify_subject(source.stem, content.text)[0], "经济学")

    def test_desktop_bridge_analyze_returns_ui_payload(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            physics = root / "物理"
            physics.mkdir()
            (physics / "mechanics.txt").write_text("force energy momentum mechanics", encoding="utf-8")
            source = root / "hw3.txt"
            source.write_text("physics mechanics force momentum", encoding="utf-8")
            output = StringIO()
            with redirect_stdout(output):
                status = desktop_main(["analyze", "--file", str(source), "--root", str(root)])
            payload = json.loads(output.getvalue())
            self.assertEqual(status, 0)
            self.assertEqual(payload["source"], str(source.resolve()))
            self.assertIn("summary", payload)
            self.assertIn("signals", payload)
            self.assertIn("changes_name", payload)
            self.assertIn("actionable", payload)

    def test_limited_text_reader_requests_only_its_byte_budget(self):
        from savepilot.core import _read_limited

        class CheckedStream(BytesIO):
            def read(self, size=-1):
                if size != 4:
                    raise AssertionError(f"unbounded read of {size} bytes")
                return super().read(size)

        with patch.object(Path, "open", return_value=CheckedStream(b"abcd" + b"x" * 100)):
            self.assertEqual(_read_limited(Path("notes.txt"), 4), "abcd")

    def test_bounded_unicode_sample_preserves_complete_characters(self):
        from savepilot.core import _read_limited

        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary) / "notes.txt"
            source.write_text("物理 力学", encoding="utf-8")
            self.assertEqual(_read_limited(source, 5), "物")
            source.write_bytes("物理 力学".encode("utf-16"))
            self.assertEqual(_read_limited(source, 5), "物")

    def test_watch_retries_a_file_that_changed_during_the_stability_check(self):
        from savepilot import cli

        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            source = base / "notes.txt"
            source.write_text("Physics mechanics force energy")
            snapshots = [{}, {source: (1, 1)}, {source: (2, 2)}, {source: (2, 2)}, {source: (2, 2)}]
            with patch.object(cli, "_snapshot", side_effect=[*snapshots, KeyboardInterrupt()]), \
                 patch.object(cli, "profiles_for_roots", return_value=[]), \
                 patch.object(cli.time, "sleep"), \
                 patch.object(cli, "_interactive_confirm") as confirm, redirect_stdout(StringIO()):
                args = cli.build_parser().parse_args(["watch", "--watch", str(base), "--root", str(base)])
                self.assertEqual(cli.command_watch(args), 0)
                confirm.assert_called_once()

    def test_desktop_scan_extracts_each_file_once_with_an_empty_archive(self):
        from savepilot import core, desktop_bridge

        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            archive, watch = base / "archive", base / "watch"
            archive.mkdir()
            watch.mkdir()
            for name in ("notes.txt", "questions.txt"):
                (watch / name).write_text("Physics mechanics force energy")
            with patch.object(core, "data_directory", return_value=base / "local"), \
                 patch.object(core, "discover_profiles", wraps=core.discover_profiles) as index, \
                 patch.object(core, "extract", side_effect=AssertionError("duplicate extraction")), \
                 patch.object(desktop_bridge, "extract", wraps=extract) as extraction, \
                 redirect_stdout(StringIO()):
                self.assertEqual(desktop_main(["scan", "--root", str(archive), "--watch", str(watch)]), 0)
                self.assertEqual(index.call_count, 1)
                self.assertEqual(extraction.call_count, 2)

    def test_relinked_destination_is_checked_before_display(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            archive, outside = base / "archive", base / "elsewhere"
            archive.mkdir()
            outside.mkdir()
            candidate = archive / "物理"
            try:
                candidate.symlink_to(outside, target_is_directory=True)
            except OSError as error:
                self.skipTest(f"directory symlinks unavailable: {error}")
            source = base / "hw3.txt"
            source.write_text("Physics mechanics force energy")
            stale = FolderProfile(str(candidate), {}, 3, 1.0, [".txt"])
            self.assertEqual(Path(recommend(source, [archive], [stale]).destination), base)

    def test_partial_index_includes_new_roots_and_drops_other_roots(self):
        from savepilot.core import profiles_for_roots

        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            first, second, removed = (base / name for name in ("first", "second", "removed"))
            for folder in (first, second, removed):
                folder.mkdir()
                (folder / "sample.txt").write_text("local document")
            cached = [FolderProfile(str(p), {}, 1, 1.0, [".txt"]) for p in (first, removed)]
            self.assertEqual({p.path for p in profiles_for_roots([first, second], cached)},
                             {str(first), str(second)})

    def test_protected_ancestor_without_profile_does_not_take_generic_schoolwork(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            folder = root / "alice-submission" / "物理"
            folder.mkdir(parents=True)
            source = root / "AP Physics Homework.txt"
            source.write_text("Physics course: force, energy and momentum")
            profile = FolderProfile(str(folder), {}, 3, 1.0, [".txt"])
            self.assertEqual(Path(recommend(source, [root], [profile]).destination), root / "物理")

    def test_geography_requires_classroom_and_topic_evidence(self):
        cases = [
            ("拓展练习", "课程标准：凭借等高线、比例尺与地貌判断高原轮廓。", "地理"),
            ("单元练习", "水循环、洋流与地表径流的练习题。讨论沿岸海洋生物及生态。", "地理"),
            ("Workshop worksheet", "Compare karst landforms and fluvial erosion.", "地理"),
            ("物种分布", "生物学教材：细胞、遗传和蛋白质是本章重点。补充了解流域。", "生物"),
            ("设备维护报告", "泵房地理位置。监测水循环、地表径流和盐度，核对阀门。", None),
            ("给水工程验收记录", "设备调试已完成。附培训课件：水循环、地表径流、盐度。", None),
            ("地理位置说明", "设备位置见附图。", None),
            ("单元练习", "按时完成以下各题。", None),
            ("地貌", "复习资料。", None),
        ]
        for title, body, expected in cases:
            with self.subTest(title=title, body=body):
                match = classify_subject(title, body)
                self.assertEqual(match[0] if match else None, expected)

    def test_geography_uses_existing_subject_folder(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            archive = base / "Archive"
            geo = archive / "Courses" / "IGCSE Physical Geography Grade 9"
            geo.mkdir(parents=True)
            source = base / "单元练习.txt"
            source.write_text("读图比较流水侵蚀、喀斯特和风沙堆积过程。", encoding="utf-8")
            self.assertEqual(Path(recommend(source, [archive], []).destination), geo)
            for name in ("IGCSE Geography Worksheet.txt", "IB Geography HL.txt", "GEOGRAPHY.txt"):
                course = base / name
                course.write_text("Geography lesson on cartography and latitude.")
                self.assertEqual(Path(recommend(course, [archive], []).destination), geo)

    def test_geography_course_selection_is_order_independent(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            archive = base / "Archive"
            courses = [archive / "Physical Geography", archive / "Human Geography"]
            for folder in courses:
                folder.mkdir(parents=True)
            profiles = [FolderProfile(str(p), {}, 0, 0.0, []) for p in courses]
            source = base / "课后练习.txt"
            generic_body = "单元练习：用水循环和地表径流解释流域水量的变化。"
            for ordered in (profiles, list(reversed(profiles))):
                source.write_text(generic_body, encoding="utf-8")
                result = recommend(source, [archive], ordered)
                self.assertEqual(Path(result.destination), archive / "地理")
                self.assertTrue(result.creates_folder)

                source.write_text("自然地理课程：" + generic_body, encoding="utf-8")
                self.assertEqual(Path(recommend(source, [archive], ordered).destination), courses[0])

            general = archive / "Geography"
            general.mkdir()
            source.write_text(generic_body, encoding="utf-8")
            self.assertEqual(Path(recommend(source, [archive], profiles).destination), general)

    def test_review_distinguishes_rename_only_from_abstention(self):
        from savepilot import desktop_bridge

        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            root = base / "Archive"
            root.mkdir()
            for filename, body, expected_label, actionable in [
                ("scan4.txt", "receipt purchase", "仅建议改名", True),
                ("notes.txt", "Revised once this morning.", "保留原位", False),
                ("homework.txt", "Physics mechanics energy force", None, True),
            ]:
                with self.subTest(filename=filename):
                    source = base / filename
                    source.write_text(body, encoding="utf-8")
                    result = recommend(source, [root], [])
                    payload = desktop_bridge._suggestion_payload(source, [root], [])
                    self.assertEqual(payload["actionable"], actionable)
                    if expected_label:
                        self.assertEqual(result.review_label, expected_label)
                        self.assertFalse(result.changes_folder)
                        self.assertEqual(payload["changes_name"], expected_label == "仅建议改名")
                    else:
                        self.assertTrue(result.changes_folder)
                        self.assertIn("%", result.review_label)

    def test_physics_subject_and_filename(self):
        content = ExtractedContent(
            "AP Physics C: Mech-1 Homework #3 force motion energy momentum",
            "PDF", "AP Physics C homework", [],
        )
        match = classify_subject("hw3", content.text)
        self.assertEqual(match[0], "物理")
        self.assertEqual(suggest_filename(Path("hw3.pdf"), content, match[0]), "AP Physics C_Mechanics_Homework 3.pdf")

    def test_standalone_ieo_document_uses_project_folder(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "[Senior] IEO China 2026 Practice Chamber with Answers.txt"
            source.write_text(
                "Economics Principles opportunity cost market supply demand elasticity GDP",
                encoding="utf-8",
            )
            suggestion = recommend(source, [root], profiles=[])
            self.assertEqual(Path(suggestion.destination), root.resolve() / "IEO经济学竞赛")
            self.assertTrue(suggestion.creates_folder)
            self.assertGreaterEqual(suggestion.confidence, .92)

    def test_ordinary_economics_assignment_requires_identity_for_competition(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "worksheet.txt"
            body = "Microeconomics problem set on supply, demand elasticity and equilibrium."
            source.write_text(body, encoding="utf-8")
            self.assertEqual(Path(recommend(source, [root], []).destination), root.resolve() / "经济学")
            relation = document_relationship(source.name, body, "IEO-paper.txt", body)
            self.assertIsNone(relation.topic_name if relation else None)

    def test_project_folder_derivation_is_not_ieo_specific(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cases = [
                ("AMC Practice Problems.txt", "mathematics algebra geometry theorem competition practice", "AMC数学竞赛"),
                ("BIOX Research Notes.txt", "biology cell genetics evolution protein research paper", "BIOX生物研究"),
                ("CSX Course Homework.txt", "computer science algorithm programming database course homework", "CSX计算机课程"),
            ]
            for name, body, expected in cases:
                source = root / name
                source.write_text(body, encoding="utf-8")
                result = recommend(source, [root], profiles=[])
                self.assertEqual(Path(result.destination), root.resolve() / expected)

    def test_profile_cannot_invent_subject(self):
        self.assertIsNone(classify_subject("hw4", "Complete questions one through ten before class"))

    def test_generic_invoice_naming(self):
        content = ExtractedContent("Invoice A1 amount due tax 2026-10-16", "PDF", "invoice amount due tax", [])
        self.assertEqual(suggest_filename(Path("scan001.pdf"), content, None), "Invoice_2026-10-16.pdf")

    def test_bilingual_names_follow_the_document_and_require_event_identity(self):
        cases = [
            ("scan001.pdf", "Seminar on Social Choice. Speaker: Dana. Venue: Main Hall. 2026-10-16", "统计", "Seminar_2026-10-16.pdf"),
            ("download.pdf", "Graduate Seminar\nSpeaker: Dr. Rowan. Agenda: discussion of regional water quality.", None, "Seminar.pdf"),
            ("download.pdf", "Graduate Seminar Speaker: Dr. Rowan. Agenda: discussion of regional water quality.", None, "Seminar.pdf"),
            ("未命名.pdf", "城市水文研讨会\n主讲人介绍，随后交流。议程包括报告和提问。", None, "研讨会.pdf"),
            ("未命名.pdf", "城市水文研讨会 主讲人介绍，随后交流。议程包括报告和提问。", None, "研讨会.pdf"),
            ("file1.pdf", "Meeting Minutes. Attendees discussed the speaker for the upcoming seminar.", None, "Meeting Minutes.pdf"),
            ("file1.pdf", "Seminar on Marine Ecology", None, "Seminar.pdf"),
            ("未命名.pdf", "专题研讨会：风险模型。主讲嘉宾及议程见附件。2026年10月16日", None, "研讨会_2026-10-16.pdf"),
            ("scan001.pdf", "Receipt: paid in full for a seminar. Total amount due today.", None, "Receipt.pdf"),
            ("scan001.pdf", "The author attended a seminar. The keynote speaker discussed trends.", None, None),
            ("hw3.pdf", "物理力学作业3：复习运动与动量，课堂上还引用了研讨会的议程。", "物理", "物理_力学_作业3.pdf"),
            ("scan001.pdf", "发票 税额与价税合计 2026年10月16日", None, "发票_2026-10-16.pdf"),
            ("Fieldwork Forum.pdf", "Seminar on ecology. Speaker: Alex.", None, None),
            ("论语.pdf", "专题研讨会：嘉宾与主讲。", None, None),
        ]
        for name, body, subject, expected in cases:
            with self.subTest(name=name, body=body):
                content = ExtractedContent(body, "PDF", body[:60], [])
                self.assertEqual(suggest_filename(Path(name), content, subject), expected)

    def test_sensitive_credentials_are_redacted_and_named(self):
        from savepilot.core import _sanitize_sensitive
        raw = '{"accessToken":"eyJheader.payload.signature","sessionToken":"private-session-value-123456"}'
        sanitized, detected = _sanitize_sensitive(raw)
        self.assertTrue(detected)
        self.assertNotIn("private-session-value-123456", sanitized)
        content = ExtractedContent(
            sanitized,
            "Office 文档",
            "检测到敏感账号凭证；具体值已隐藏。",
            ["敏感凭证值已隐藏"],
        )
        self.assertEqual(
            suggest_filename(Path("1009.docx"), content, None),
            "Sensitive Credentials_Do Not Share.docx",
        )
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "1009.txt"
            source.write_text(raw, encoding="utf-8")
            result = recommend(source, [root], profiles=[])
            self.assertEqual(Path(result.destination), root.resolve() / "敏感资料")
            self.assertGreaterEqual(result.confidence, .99)

    def test_protected_project_folder_is_not_hijacked(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "van Linden.docx"
            source.write_text("misinformation repetition truth memory", encoding="utf-8")
            project = root / "数学竞赛提交_0915"
            nested = project / "research_extension"
            nested.mkdir(parents=True)
            profiles = [
                FolderProfile(str(project), {"misinformation": .8, "truth": .6}, 11, .08, [".md"]),
                FolderProfile(str(nested), {"misinformation": .8, "truth": .6}, 8, .42, [".md"]),
            ]
            result = recommend(source, [root], profiles)
            self.assertEqual(Path(result.destination).resolve(), root.resolve())

    def test_document_fallback_requires_independent_evidence(self):
        cases = [
            ("Boarding pass, Flight SQ051, Gate D02", "旅行"),
            ("电子登机牌 登机口B12座位15C", "旅行"),
            ("Boarding pass with one assigned seat 3A.", None),
            ("Boarding pass template: gate A2, seat 02A", None),
            ("登机牌样张，航班号 MU123，座位 11C", None),
            ("Code review: verify the parser's error handling.", "代码"),
            ("合并请求：请补充单元测试，检查异常处理。", "代码"),
            ("A building code review on parsing the proposed language.", None),
            ("A code review was scheduled for next week.", None),
            ("A biology worksheet on genetics and evolution mentioned a pull request for a parser.", "生物"),
            ("Receipt. Merchant, amount paid. Boarding pass: seat 32A, gate G2.", "收据"),
        ]
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            archive = base / "archive"
            archive.mkdir()
            source = base / "notes.txt"
            for body, expected in cases:
                with self.subTest(body=body):
                    source.write_text(body, encoding="utf-8")
                    result = recommend(source, [archive], [])
                    self.assertEqual(Path(result.destination), archive / expected if expected else base)

    def test_deferred_project_checks_keep_the_best_two_valid_folders(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            archive = base / "archive"
            source = base / "scan.txt"
            source.write_text("zircon")
            profiles = []
            # The closest two matches are protected. The fourth profile scores
            # below the acceptance threshold but is still a valid runner-up.
            for label, weight in [("alpha-submission/work", .99), ("beta-award/tests", .96),
                                  ("minerals", .21), ("engineering", .18)]:
                folder = archive / label
                folder.mkdir(parents=True)
                profiles.append(FolderProfile(str(folder), {"zircon": weight}, 2, 1, []))
            self.assertEqual(Path(recommend(source, [archive], profiles).destination), base)
            (archive / "engineering").rmdir()
            self.assertEqual(Path(recommend(source, [archive], profiles).destination), archive / "minerals")
            source.write_text("alpha zircon")
            self.assertEqual(Path(recommend(source, [archive], profiles).destination), archive / "alpha-submission/work")

    def test_cached_labels_never_authorize_a_relinked_candidate(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            archive = base / "archive"
            top = archive / "minerals"
            next_best = archive / "research"
            for folder in (top, next_best):
                folder.mkdir(parents=True)
            source = base / "scan.txt"
            source.write_text("zircon")
            profiles = [FolderProfile(str(folder), {"zircon": weight}, 2, 1, [])
                        for folder, weight in ((top, .95), (next_best, .60))]
            self.assertEqual(Path(recommend(source, [archive], profiles).destination), top)
            top.rmdir()
            try:
                top.symlink_to(base, target_is_directory=True)
            except OSError as error:
                self.skipTest(f"directory symlinks unavailable: {error}")
            self.assertEqual(Path(recommend(source, [archive], profiles).destination), next_best)

    def test_confirm_move_is_collision_safe(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary); inbox = root / "inbox"; target = root / "target"
            inbox.mkdir(); target.mkdir()
            source = inbox / "hw3.pdf"; source.write_bytes(b"one")
            (target / "physics.pdf").write_bytes(b"existing")
            from savepilot.core import Suggestion
            suggestion = Suggestion(str(source), str(target), "physics.pdf", "test", .9, False)
            moved = confirm_move(suggestion)
            self.assertEqual(moved.name, "physics 2.pdf")
            self.assertEqual((target / "physics.pdf").read_bytes(), b"existing")

    def test_cross_folder_document_relationship(self):
        relation = document_relationship(
            "建模2.docx",
            "投资组合模型在风险约束下优化股票资产配置，使预期收益最大并讨论标准差。",
            "金融数据问题讨论.md",
            "Markowitz portfolio optimization 分配股票与银行资产，权衡 expected return 和 volatility risk。",
        )
        self.assertIsNotNone(relation)
        self.assertEqual(relation.topic_name, "数学建模进阶课")

    def test_author_overlap_is_a_hard_negative(self):
        relation = document_relationship(
            "van Linden.docx",
            "Van der Linden studies misinformation repetition and perceived truth.",
            "数学竞赛提交.pdf",
            "Van der Linden is cited once in a bibliography for an unrelated geometry project.",
        )
        self.assertIsNone(relation)


if __name__ == "__main__":
    unittest.main()
