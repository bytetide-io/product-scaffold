import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
RULES = Path(".scaffold/agent/engineering.md")
HOOK = Path(".scaffold/agent/guard_edits.py")


class ScaffoldTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temporary.cleanup)
        cls.base = Path(temporary.name)
        cls.upstream = cls.base / "upstream"
        subprocess.run(["git", "clone", "-q", "--no-tags", str(REPO), str(cls.upstream)], check=True)
        cls.git(cls.upstream, "tag", "v1.0.0")
        for relative in (RULES, HOOK):
            path = cls.upstream / "managed" / relative
            path.write_text(path.read_text() + "\n")
        starter = cls.upstream / "starter/README.md"
        starter.write_text("A new starter README\n")
        cls.git(cls.upstream, "add", ".")
        cls.git(cls.upstream, "-c", "user.name=Scaffold Test", "-c",
                "user.email=test@example.invalid", "commit", "-qm", "Second release")
        cls.git(cls.upstream, "tag", "v1.1.0")

    @staticmethod
    def git(root, *args):
        subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True)

    def scaffold(self, command, project, version, *args, ok=True):
        result = subprocess.run([sys.executable, str(self.upstream / "scaffold.py"),
                                 command, str(project), version, *args],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, ok, result.stderr)
        return result

    def test_create_update_and_retry(self):
        project = self.base / "new"
        self.scaffold("new", project, "v1.0.0")
        (project / "README.md").write_text("Product documentation\n")
        before = (project / RULES).read_bytes()
        self.scaffold("update", project, "v1.1.0")
        count = self.scaffold("update", project, "v1.1.0")
        self.assertIn("(0 files changed)", count.stdout)
        self.assertEqual((project / "README.md").read_text(), "Product documentation\n")
        self.assertEqual((project / RULES).read_bytes(), before + b"\n")
        self.scaffold("update", project, "v1.0.0", ok=False)

    def test_adopt_preserves_local_edits_and_fails_before_writing(self):
        project = self.base / "existing"
        project.mkdir()
        self.git(project, "init", "-q")
        (project / "Makefile").write_text("Original Makefile\n")
        self.scaffold("adopt", project, "v1.0.0")
        self.assertFalse((project / "compose.yaml").exists())
        (project / RULES).write_text("Local rules\n")
        before_hook = (project / HOOK).read_bytes()
        before_lock = (project / "scaffold.lock").read_bytes()
        error = self.scaffold("update", project, "v1.1.0", ok=False)
        self.assertIn(str(RULES), error.stderr)
        self.assertEqual((project / HOOK).read_bytes(), before_hook)
        self.assertEqual((project / "scaffold.lock").read_bytes(), before_lock)
        self.scaffold("update", project, "v1.1.0", "--keep", str(RULES))
        self.assertEqual((project / RULES).read_text(), "Local rules\n")
        self.assertEqual((project / "Makefile").read_text(), "Original Makefile\n")
        self.assertIn(str(RULES), json.loads((project / "scaffold.lock").read_text())["overrides"])

    def test_managed_symlink_is_rejected(self):
        project = self.base / "symlinks"
        project.mkdir()
        self.git(project, "init", "-q")
        outside = self.base / "outside"
        outside.mkdir()
        (project / ".scaffold").symlink_to(outside, target_is_directory=True)
        self.scaffold("adopt", project, "v1.0.0", ok=False)
        self.assertEqual(list(outside.iterdir()), [])
        self.assertFalse((project / "scaffold.lock").exists())


if __name__ == "__main__":
    unittest.main()
