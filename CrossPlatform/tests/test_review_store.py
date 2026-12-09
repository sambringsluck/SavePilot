import json
import os
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from savepilot import cli, core, desktop_bridge, review_store


class ReviewDecisionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.inbox = self.root / "inbox"
        self.inbox.mkdir()
        self.archive = self.root / "archive"
        self.archive.mkdir()
        self.state = self.root / "private-state"
        patch_data = patch.object(core, "data_directory", return_value=self.state)
        patch_data.start()
        self.addCleanup(patch_data.stop)
        self.source = self.inbox / "notes.txt"
        self.source.write_text("Physics worksheet: force energy and momentum.")

    def bridge(self, *args):
        output = StringIO()
        with redirect_stdout(output):
            self.assertEqual(desktop_bridge.main(list(map(str, args))), 0)
        return json.loads(output.getvalue())

    def analyze(self, path=None):
        return self.bridge("analyze", "--review", "--file", path or self.source, "--root", self.archive)

    def test_keep_persists_in_new_process_but_reused_name_is_reviewable(self):
        pending = self.analyze()
        self.bridge("keep", "--source", self.source, "--revision", pending["revision"])
        script = (
            "from pathlib import Path; import sys; from savepilot import core, desktop_bridge;"
            "core.data_directory=lambda:Path(sys.argv[1]);"
            "sys.exit(desktop_bridge.main(sys.argv[2:]))"
        )
        output = subprocess.check_output([
            sys.executable, "-c", script, str(self.state), "analyze", "--review",
            "--file", str(self.source), "--root", str(self.archive)
        ], text=True)
        self.assertIsNone(json.loads(output))
        # Simulate another download with exactly the same name, size and mtime.
        previous = self.source.stat()
        replacement = self.inbox / "replacement"
        replacement.write_bytes(b"x" * previous.st_size)
        os.utime(replacement, ns=(previous.st_atime_ns, previous.st_mtime_ns))
        os.replace(replacement, self.source)
        self.assertNotEqual(self.analyze()["revision"], pending["revision"])

    def test_in_place_edit_requeues_and_stale_decision_leaves_file_alone(self):
        before = self.analyze()
        self.bridge("keep", "--source", self.source, "--revision", before["revision"])
        self.source.write_text("Updated homework")
        self.assertNotEqual(self.analyze()["revision"], before["revision"])
        with self.assertRaises(review_store.OutdatedReview):
            review_store.decide(self.source, before["revision"], lambda: self.fail("moved edited file"))

    def test_edited_destination_collision_and_rename_in_watched_directory(self):
        for folder in (self.archive, self.inbox):
            with self.subTest(folder=folder):
                self.source.write_text("New class worksheet " + folder.name)
                occupied = folder / "chosen.txt"
                occupied.write_text("existing")
                expected = folder / "chosen 2.txt"
                result = self.bridge("confirm", "--source", self.source, "--destination", folder,
                                     "--name", occupied.name, "--revision", self.analyze()["revision"])
                self.assertEqual(Path(result["destination"]), expected)
                self.assertEqual(occupied.read_text(), "existing")
                self.assertTrue(review_store.handled(expected, result["revision"]))
                self.assertIsNone(self.analyze(expected))
                self.assertIsNone(self.analyze())
                expected.write_text("updated")
                self.assertIsNotNone(self.analyze(expected))

    def test_inflight_extraction_cannot_publish_after_keep_or_edit(self):
        stamp = review_store.revision(self.source)
        self.assertIsNone(review_store.analyze_pending(
            self.source, lambda: review_store.decide(self.source, stamp)))
        self.source.write_text("new version")
        self.assertIsNone(review_store.analyze_pending(
            self.source, lambda: self.source.write_text("changed during processing")))

    def test_scan_skips_receipted_files_without_consuming_the_limit(self):
        pending = self.inbox / "later.txt"
        pending.write_text("physics mechanics momentum momentum")
        self.source.touch()
        review_store.decide(self.source, review_store.revision(self.source))
        rows = self.bridge("scan", "--review", "--watch", self.inbox,
                           "--root", self.archive, "--limit", 1)
        self.assertTrue(any(row["source"] == str(pending) for row in rows))
        self.assertFalse(any(row["actionable"] and row["source"] == str(self.source) for row in rows))

    def test_concurrent_decisions_can_only_apply_once(self):
        stamp = review_store.revision(self.source)
        def keep(_):
            try:
                review_store.decide(self.source, stamp)
                return True
            except review_store.OutdatedReview:
                return False
        with ThreadPoolExecutor(max_workers=2) as pool:
            self.assertCountEqual(pool.map(keep, range(2)), [True, False])

    def test_snooze_remains_transient(self):
        stamp = review_store.revision(self.source)
        proposal = core.recommend(self.source, [self.archive], [])
        with patch("builtins.input", return_value="s"), redirect_stdout(StringIO()):
            cli._interactive_confirm(proposal, stamp)
        self.assertEqual(self.analyze()["revision"], stamp)
