import json
import os
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr, redirect_stdout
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

    def test_scan_of_handled_revisions_skips_index_but_still_removes_rows(self):
        stamp = review_store.revision(self.source)
        review_store.decide(self.source, stamp)
        scan = ("scan", "--review", "--watch", self.inbox, "--root", self.archive)
        with patch.object(desktop_bridge, "profiles_for_roots", side_effect=AssertionError("unnecessary index")):
            self.assertEqual(self.bridge(*scan), [
                {"source": str(self.source), "revision": stamp, "actionable": False}
            ])
        self.source.write_text("Physics worksheet update: force, energy, motion.")
        with patch.object(desktop_bridge, "profiles_for_roots", wraps=core.profiles_for_roots) as index:
            rows = self.bridge(*scan)
            index.assert_called_once()
            self.assertTrue(rows[0]["actionable"])
            self.assertNotEqual(rows[0]["revision"], stamp)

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


    def guarded(self, source, folder, name, action):
        stdout, stderr = StringIO(), StringIO()
        with redirect_stdout(stdout), redirect_stderr(stderr):
            code = desktop_bridge.main(["confirm", "--source", str(source), "--destination", str(folder),
                                        "--name", name, "--revision", review_store.revision(source),
                                        "--expected-action", action])
        return code, json.loads(stderr.getvalue() if code else stdout.getvalue())

    def folder_link(self, target):
        alias = self.root / "alias"
        try:
            alias.symlink_to(target, target_is_directory=True)
        except OSError as error:
            self.skipTest(f"symlink unavailable: {error}")
        return alias

    def test_real_path_cannot_turn_confirmed_keep_or_rename_into_move(self):
        alias = self.folder_link(self.archive)
        destination = alias / "new"
        for action, name in (("keep", self.source.name), ("rename", "renamed.txt")):
            with self.subTest(action=action):
                code, payload = self.guarded(self.source, destination, name, action)
                self.assertEqual(code, 1)
                self.assertIn(str(self.archive / "new" / name), payload["error"])
                self.assertTrue(self.source.is_file())
                self.assertFalse((self.archive / "new").exists())
                self.assertFalse(self.state.exists())

    def test_parent_after_directory_link_uses_the_host_filesystem(self):
        other = self.root / "other"
        nested = other / "nested"
        nested.mkdir(parents=True)
        offsite = other / self.inbox.name
        offsite.mkdir()
        alias = self.folder_link(nested)
        ambiguous = alias / ".." / self.inbox.name
        # Probe how the OS opens this exact path independently of plan_move.
        # Windows can collapse ".." before traversing the directory link.
        for folder in (self.inbox, offsite):
            (folder / "location.txt").write_text(str(folder), encoding="utf-8")
        actual_folder = Path((ambiguous / "location.txt").read_text(encoding="utf-8"))
        self.assertIn(actual_folder, (self.inbox, offsite))
        for action in ("keep", "rename"):
            with self.subTest(action=action):
                source = self.inbox / f"{action}.txt"
                source.write_bytes(b"synthetic worksheet")
                name = source.name if action == "keep" else "renamed.txt"
                code, payload = self.guarded(source, ambiguous, name, action)
                if actual_folder == self.inbox:
                    self.assertEqual(code, 0)
                    target = self.inbox / name
                    self.assertEqual(Path(payload["destination"]), target)
                    self.assertEqual(target.read_bytes(), b"synthetic worksheet")
                    self.assertTrue(review_store.handled(target, payload["revision"]))
                else:
                    self.assertEqual(code, 1)
                    self.assertIn(str(offsite / name), payload["error"])
                    self.assertEqual(source.read_bytes(), b"synthetic worksheet")
                    self.assertFalse(self.state.exists())
                self.assertFalse((offsite / name).exists())

    def test_guard_preserves_collision_suffix_and_records_actual_destination(self):
        for index, action in enumerate(("move", "move-and-rename", "rename")):
            with self.subTest(action=action):
                source = self.inbox / f"source{index}.txt"
                source.write_text("reviewed")
                folder = self.inbox if action == "rename" else self.archive
                name = source.name if action == "move" else f"chosen{index}.txt"
                occupied = folder / name
                occupied.write_text("unchanged")
                code, payload = self.guarded(source, folder, name, action)
                target = folder / f"{Path(name).stem} 2.txt"
                self.assertEqual(code, 0)
                self.assertEqual(Path(payload["destination"]), target)
                self.assertEqual(occupied.read_text(), "unchanged")
                self.assertEqual(target.read_text(), "reviewed")
                self.assertTrue(review_store.handled(target, payload["revision"]))

    def test_guard_accepts_all_four_authorized_actions_and_records_actual_target(self):
        for index, (action, folder, edited) in enumerate((
                ("keep", self.archive / ".." / "inbox", False),
                ("rename", self.inbox / ".", True),
                ("move", self.archive, False),
                ("move-and-rename", self.archive, True))):
            with self.subTest(action=action):
                path = self.inbox / f"source{index}.txt"
                path.write_text("original")
                name = f"edited{index}" if edited else path.name
                code, payload = self.guarded(path, folder, name, action)
                self.assertEqual(code, 0)
                final = folder.resolve() / (name + ".txt" if edited else name)
                self.assertEqual(Path(payload["destination"]), final)
                self.assertEqual(final.read_text(), "original")
                self.assertTrue(review_store.handled(final, payload["revision"]))

    def test_sidecar_outputs_unicode_data_and_errors_through_ascii_pipes(self):
        path = self.inbox / "地理练习.txt"
        path.write_text("synthetic geography worksheet")
        env = dict(os.environ, PYTHONIOENCODING="ascii")
        script = (
            "from pathlib import Path; import sys; from savepilot import core, desktop_bridge;"
            "core.data_directory=lambda:Path(sys.argv[1]);sys.exit(desktop_bridge.main(sys.argv[2:]))"
        )
        args = [sys.executable, "-c", script, str(self.state)]
        result = subprocess.run([*args, "analyze", "--file", str(path), "--root", str(self.archive)],
                                env=env, capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout.decode("ascii"))["source"], str(path))
        result = subprocess.run([*args, "confirm", "--source", str(path), "--destination", str(self.archive),
                                 "--name", path.name, "--expected-action", "keep"],
                                env=env, capture_output=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("文件仍在原位", json.loads(result.stderr.decode("ascii"))["error"])
        self.assertTrue(path.is_file())
