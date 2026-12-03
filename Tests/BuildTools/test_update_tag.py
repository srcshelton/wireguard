# SPDX-License-Identifier: MIT
import importlib.util
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/check-release-tag.py"
SPEC = importlib.util.spec_from_file_location("release_tag", SCRIPT)
TAG = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(TAG)


class ReleaseTagTests(unittest.TestCase):
    def test_exact_checkout_tag_and_version(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.check_output(["git", "-C", root, "-c", "user.name=Fixture", "-c",
                                                "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false",
                                                "-c", "tag.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args], text=True).strip()
            git("init", "--quiet")
            source = root / "Sources/WireGuardApp/Config/Version.xcconfig"
            source.parent.mkdir(parents=True)
            source.write_text("VERSION_NAME = 1.2.3\nVERSION_ID = 45\n")
            git("add", ".")
            git("commit", "--quiet", "-m", "Fixture")
            git("tag", "-a", "1.2.3-45", "-m", "Fixture release")
            self.assertEqual(TAG.check(root, "1.2.3-45"), git("rev-parse", "HEAD"))
            with self.assertRaises(ValueError):
                TAG.check(root, "1.2.4-46")
            (root / "change").touch()
            with self.assertRaises(ValueError):
                TAG.check(root, "1.2.3-45")
            git("add", "change")
            git("commit", "--quiet", "-m", "Next change")
            with self.assertRaises(ValueError):
                TAG.check(root, "1.2.3-45")
