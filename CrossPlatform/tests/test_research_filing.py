import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from savepilot import core


class ResearchFilingTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.archive = self.base / "archive"
        self.inbox = self.base / "inbox"
        self.archive.mkdir()
        self.inbox.mkdir()
        data = patch.object(core, "data_directory", return_value=self.base / "app-state")
        data.start()
        self.addCleanup(data.stop)
        self.course = self.archive / "统计"
        self.course.mkdir()
        for i in range(2):
            (self.course / f"lesson{i}.txt").write_text("Statistics lecture on probability, variance and distribution.")

    def recommend(self, name, body):
        source = self.inbox / name
        source.write_text(body, encoding="utf-8")
        return core.recommend(source, [self.archive])

    def test_defense_with_incidental_methods_needs_a_unique_project_identity(self):
        name = "Larch_Award_Final_Beamer.tex"
        body = "Credit mechanism design in repeated games. Research defense. Methods: distribution, probability, variance."
        suggestion = self.recommend(name, body)
        self.assertEqual(Path(suggestion.destination), self.inbox)
        self.assertEqual(suggestion.proposed_file_name, name)

        project = self.archive / "Larch Award"
        project.mkdir()
        self.assertEqual(Path(self.recommend(name, body).destination), project)
        # The project folder may be empty; its identity must still be specific.
        self.assertEqual(Path(self.recommend("Alder_Award_Final_Beamer.tex", body).destination), self.inbox)
        self.assertEqual(Path(self.recommend("Larchwood_Award_Final_Beamer.tex", body).destination), self.inbox)

    def test_course_profile_does_not_absorb_a_defense_via_two_shared_methods(self):
        ap = self.archive / "AP Statistics"
        self.course.rename(ap)
        (ap / "lesson0.txt").write_text("Probability distribution; the probability of each state of a distribution.")
        (ap / "lesson1.txt").write_text("Probability distribution: a distribution gives the probability of each outcome.")
        name = "Hearth_Award_Final_Beamer.tex"
        body = "Credit mechanisms in repeated games. Research defense. Distribution of balances; probability of cooperation."
        self.assertEqual(Path(self.recommend(name, body).destination), self.inbox)
        project = self.archive / "Hearth Award"
        project.mkdir()
        (project / "checklist.txt").write_text("Submission checklist. Milestone deadlines and printing.")
        self.assertEqual(Path(self.recommend(name, body).destination), project)

    def test_ambiguous_project_and_unselected_symlink_stay_in_place(self):
        name = "Wren_Award_Final_Beamer.tex"
        body = "Research defense. Our contribution is a mechanism evaluation with probability distribution and variance."
        for year in ("2024", "2026"):
            (self.archive / f"Wren Award {year}").mkdir()
        self.assertEqual(Path(self.recommend(name, body).destination), self.inbox)
        self.assertEqual(Path(self.recommend("Wren_Award_2026_Final_Beamer.tex", body).destination),
                         self.archive / "Wren Award 2026")

        outside = self.base / "Alder Award"
        outside.mkdir()
        try:
            (self.archive / outside.name).symlink_to(outside, target_is_directory=True)
        except OSError:
            return  # The ambiguity checks above apply even on hosts without symlink privileges.
        self.assertEqual(Path(self.recommend("Alder_Award_Final_Beamer.tex", body).destination), self.inbox)

    def test_coursework_preserves_subject_and_final_alone_is_inconclusive(self):
        controls = [
            ("AP_Statistics_Final_Beamer.tex", "Statistics worksheet: regression, variance and probability. A research defense is one example.", self.course),
            ("Mathematics_Competition_Training_Problem_Set.tex", "Mathematics practice problems: geometry, algebra and integral calculus.", self.archive / "数学"),
            ("Mathematics_Competition_Paper.tex", "Problem 1. Prove the geometry theorem using algebra and a vector construction.", self.archive / "数学"),
            ("Final.tex", "For distribution to the team.", self.inbox),
        ]
        for name, body, expected in controls:
            with self.subTest(name=name):
                self.assertEqual(Path(self.recommend(name, body).destination), expected)

    def test_empty_named_project_under_a_generic_project_group(self):
        target = self.archive / "竞赛项目" / "Cedar Award"
        target.mkdir(parents=True)
        result = self.recommend("CedarAwardFinalBeamer.tex", "A contribution on repeated games and credit. Methods: distribution, probability and variance.")
        self.assertEqual(Path(result.destination), target)

    def test_chinese_named_research_deliverable_and_classroom_reference(self):
        project = self.archive / "松湾科研奖"
        project.mkdir()
        body = "本次研究答辩验证工程模型。正文讨论概率、分布和方差。"
        self.assertEqual(Path(self.recommend("松湾科研奖_论文答辩.tex", body).destination), project)
        self.assertEqual(Path(self.recommend("统计课件_答辩案例.tex", "统计课程用研究答辩案例讨论概率、分布、方差。").destination), self.course)
