"""Tests for generate_agent_formats.py (stdlib unittest only).

Run from the repository root with:
    python3 -m unittest discover tests
"""

import contextlib
import io
import os
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT))

import generate_agent_formats as gen  # noqa: E402


def write_skill(skills_dir: Path, dir_name: str, name: str, description: str, body: str) -> None:
    """Create skills_dir/dir_name/SKILL.md with frontmatter and a rules body."""
    skill_dir = skills_dir / dir_name
    skill_dir.mkdir(parents=True, exist_ok=True)
    content = f"---\nname: {name}\ndescription: {description}\n---\n\n# Title\n\n{body}"
    (skill_dir / "SKILL.md").write_text(content, encoding="utf-8")


def load_quietly(skills_dir: Path) -> list:
    """Load skills while discarding the generator's warnings."""
    with contextlib.redirect_stdout(io.StringIO()):
        return gen.load_skills(skills_dir)


class ParseFrontmatterTest(unittest.TestCase):
    def test_returns_none_without_leading_delimiter(self):
        self.assertIsNone(gen.parse_frontmatter("name: x\ndescription: y\n---\n"))
        self.assertIsNone(gen.parse_frontmatter("intro\n---\nname: x\n---\n"))

    def test_keeps_colons_inside_values(self):
        content = "---\nname: rule\ndescription: Use this: for queries\n---\n# body\n"
        self.assertEqual(
            gen.parse_frontmatter(content),
            {"name": "rule", "description": "Use this: for queries"},
        )


class ExtractRulesTest(unittest.TestCase):
    def test_returns_none_without_level_two_heading(self):
        self.assertIsNone(gen.extract_rules("# Title\n\nbody\n### deeper\n"))

    def test_ignores_heading_on_line_zero(self):
        self.assertIsNone(gen.extract_rules("## Only heading\n\nbody"))

    def test_starts_at_first_heading_after_line_zero(self):
        content = "## First\nx\n## Second\ny"
        self.assertEqual(gen.extract_rules(content), "## Second\ny")


class LoadSkillsTest(unittest.TestCase):
    def test_skips_non_skill_entries_and_sorts_by_name_then_skill_name(self):
        with tempfile.TemporaryDirectory() as tmp:
            skills_dir = Path(tmp)
            write_skill(skills_dir, "zeta-rules", "zeta", "Z.", "## Z\n\nz\n")
            write_skill(skills_dir, "b-alpha", "alpha", "A.", "## A\n\na\n")
            write_skill(skills_dir, "a-alpha", "alpha", "A.", "## A\n\na\n")
            (skills_dir / "no-skill-file").mkdir()
            (skills_dir / "no-skill-file" / "README.md").write_text("x", encoding="utf-8")
            (skills_dir / "notes.txt").write_text("not a skill", encoding="utf-8")

            skills = load_quietly(skills_dir)

        self.assertEqual(
            [(s["name"], s["skill_name"]) for s in skills],
            [("alpha", "a-alpha"), ("alpha", "b-alpha"), ("zeta", "zeta-rules")],
        )


class CategoryForTest(unittest.TestCase):
    def test_known_prefix_maps_to_category(self):
        self.assertEqual(gen.category_for("ef-core-query-review"), "EF Core")

    def test_unknown_prefix_is_title_cased_first_segment(self):
        self.assertEqual(gen.category_for("zebra-stripes-review"), "Zebra")


class RenderRuleTest(unittest.TestCase):
    def test_starts_with_name_then_description(self):
        skill = {
            "name": "my-rule",
            "description": "Does a thing.",
            "rules": "## Heading\n\nbody",
            "skill_name": "dir-name",
        }
        self.assertEqual(
            gen.render_rule(skill),
            "# my-rule\n\nDoes a thing.\n\n## Heading\n\nbody",
        )


class MainTest(unittest.TestCase):
    def test_main_writes_all_formats_and_removes_stale_outputs(self):
        original_cwd = os.getcwd()
        with tempfile.TemporaryDirectory() as tmp:
            workdir = Path(tmp)
            skills_dir = workdir / "skills"
            write_skill(skills_dir, "first-skill", "first-skill", "First.", "## One\n\n- a\n")
            write_skill(skills_dir, "second-skill", "second-skill", "Second.", "## Two\n\n- b\n")

            (workdir / "AGENTS.md").write_text("stale", encoding="utf-8")
            (workdir / ".windsurfrules").mkdir()
            (workdir / ".windsurfrules" / "stale.md").write_text("stale", encoding="utf-8")
            (workdir / ".clinerules").mkdir()
            (workdir / ".clinerules" / "stale.clinerules").write_text("stale", encoding="utf-8")

            os.chdir(workdir)
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    exit_code = gen.main()
            finally:
                os.chdir(original_cwd)

            self.assertEqual(exit_code, 0)
            skills = load_quietly(skills_dir)
            self.assertEqual(
                (workdir / "AGENTS.md").read_text(encoding="utf-8"),
                gen.render_agents_md(skills),
            )
            self.assertEqual(
                sorted(p.name for p in (workdir / ".windsurfrules").iterdir()),
                ["first-skill.md", "second-skill.md"],
            )
            self.assertEqual(
                sorted(p.name for p in (workdir / ".clinerules").iterdir()),
                ["first-skill.clinerules", "second-skill.clinerules"],
            )
            for skill in skills:
                self.assertEqual(
                    (workdir / ".windsurfrules" / f"{skill['skill_name']}.md").read_text(encoding="utf-8"),
                    gen.render_rule(skill),
                )
                self.assertEqual(
                    (workdir / ".clinerules" / f"{skill['skill_name']}.clinerules").read_text(encoding="utf-8"),
                    gen.render_rule(skill),
                )


class CommittedOutputsDriftTest(unittest.TestCase):
    """The committed generated files must equal what the generator produces from skills/."""

    def test_committed_outputs_match_generator(self):
        skills = load_quietly(REPO_ROOT / "skills")

        with tempfile.TemporaryDirectory() as tmp:
            generated_root = Path(tmp)
            gen.write_text(generated_root / "AGENTS.md", gen.render_agents_md(skills))
            for skill in skills:
                gen.write_text(
                    generated_root / ".windsurfrules" / f"{skill['skill_name']}.md",
                    gen.render_rule(skill),
                )
                gen.write_text(
                    generated_root / ".clinerules" / f"{skill['skill_name']}.clinerules",
                    gen.render_rule(skill),
                )

            generated_files = sorted(
                p.relative_to(generated_root).as_posix()
                for p in generated_root.rglob("*")
                if p.is_file()
            )
            committed_files = sorted(
                p
                for p in (
                    ["AGENTS.md"]
                    + [f".windsurfrules/{f.name}" for f in (REPO_ROOT / ".windsurfrules").glob("*.md")]
                    + [f".clinerules/{f.name}" for f in (REPO_ROOT / ".clinerules").glob("*.clinerules")]
                )
            )

            mismatches = []
            if generated_files != committed_files:
                mismatches.append(
                    f"file set differs: generated={generated_files} committed={committed_files}"
                )
            for rel in sorted(set(generated_files) & set(committed_files)):
                expected = (generated_root / rel).read_text(encoding="utf-8")
                actual = (REPO_ROOT / rel).read_text(encoding="utf-8")
                if expected != actual:
                    mismatches.append(rel)

        self.assertEqual(
            mismatches,
            [],
            "committed generated files are stale; run python3 generate_agent_formats.py",
        )


if __name__ == "__main__":
    unittest.main()
