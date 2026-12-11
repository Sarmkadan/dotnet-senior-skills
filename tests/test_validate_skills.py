"""Tests for validate_skills.validate_frontmatter and generate_agent_formats CRLF handling (stdlib unittest only).

Run from the repository root with:
    python3 -m unittest discover tests
"""

import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT))

import generate_agent_formats as gen  # noqa: E402
import validate_skills as vs  # noqa: E402


def write_skill(root: Path, dir_name: str, frontmatter_lines: list[str], newline: str = "\n") -> Path:
    """Create root/dir_name/SKILL.md with the given frontmatter lines and return its path."""
    skill_dir = root / dir_name
    skill_dir.mkdir(parents=True, exist_ok=True)
    body = "\n".join(["---", *frontmatter_lines, "---", "", "# Title", "", "## Rules", "", "Do the thing."]) + "\n"
    skill_file = skill_dir / "SKILL.md"
    skill_file.write_bytes(body.replace("\n", newline).encode("utf-8"))
    return skill_file


def validate_quietly(skill_file: Path) -> bool:
    """Run validate_frontmatter while discarding its console output."""
    with contextlib.redirect_stdout(io.StringIO()):
        return vs.validate_frontmatter(skill_file)


class ValidateFrontmatterTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def test_valid_skill_passes(self):
        skill = write_skill(self.root, "ef-no-tracking", [
            "name: ef-no-tracking",
            "description: Use AsNoTracking for read-only queries.",
        ])
        self.assertTrue(validate_quietly(skill))

    def test_name_must_match_directory(self):
        skill = write_skill(self.root, "alpha", [
            "name: beta",
            "description: Mismatched name.",
        ])
        self.assertFalse(validate_quietly(skill))

    def test_multiline_description_is_rejected(self):
        skill = write_skill(self.root, "async-cancel", [
            "name: async-cancel",
            "description:",
            "  Folded text that continues",
            "  onto the next line.",
        ])
        self.assertFalse(validate_quietly(skill))

    def test_folded_description_indicator_is_rejected(self):
        skill = write_skill(self.root, "async-cancel", [
            "name: async-cancel",
            "description: >-",
            "  Folded text.",
        ])
        self.assertFalse(validate_quietly(skill))

    def test_crlf_file_with_valid_frontmatter_passes(self):
        skill = write_skill(self.root, "di-scope", [
            "name: di-scope",
            "description: Scoped services must not be injected into singletons.",
        ], newline="\r\n")
        self.assertTrue(validate_quietly(skill))

    def test_crlf_file_still_detects_name_mismatch(self):
        skill = write_skill(self.root, "di-scope", [
            "name: di-other",
            "description: Mismatched name in a CRLF file.",
        ], newline="\r\n")
        self.assertFalse(validate_quietly(skill))


class ParseFrontmatterCrlfTest(unittest.TestCase):
    def test_crlf_content_parses_like_lf(self):
        content = "---\r\nname: di-scope\r\ndescription: Example.\r\n---\r\n\r\n## Rules\r\n"
        self.assertEqual(
            gen.parse_frontmatter(content),
            {"name": "di-scope", "description": "Example."},
        )


if __name__ == "__main__":
    unittest.main()
