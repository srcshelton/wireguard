#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise real linters with isolated, deliberately invalid files."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class LintTests(unittest.TestCase):
    def test_rejects_invalid_sources(self):
        samples = [
            ("asset.json", '{"name":0,"name":1}', "duplicate JSON key"),
            ("number.json", '{"number":NaN}', "not a JSON number"),
            ("Labels.xcstrings", '{"sourceLanguage":"en","sourceLanguage":"fr"}', "duplicate JSON key"),
            ("settings.yaml", "setting: one\nsetting: two\n", "key-duplicates"),
            (".github/workflows/bad.yml",
             "on: push\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - rn: echo test\n", "rn"),
            ("Bad.swift", "func extract(_ value: Any) -> String { value as! String }\n", "force_cast"),
            ("broken.c", "#include <stdlib.h>\nvoid broken(void) { int *p = malloc(1); free(p); free(p); }\n",
             "free released memory"),
            ("broken.m", "#import <Foundation/Foundation.h>\nint unused(void) { int unusedValue; return 0; }\n",
             "unused variable"),
            ("broken.py", "print(unknown_name)\n", "F821"),
            ("broken.sh", "#!/bin/sh\nexit 999\n", "SC2242"),
            ("hook", "#!/usr/bin/env bash\nexit 999\n", "SC2242"),
            ("bad.go", "package a\nvar number=1\n", "gofmt"),
            ("bad.svg", "<svg><title></svg>", "mismatched tag"),
            ("bad.plist", "<plist><dict><key>a</key></plist>", "bad.plist"),
        ]
        with tempfile.TemporaryDirectory() as directory:
            for name, contents, diagnostic in samples:
                with self.subTest(name=name):
                    path = Path(directory) / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text(contents)
                    if contents.startswith("#!"):
                        path.chmod(0o700)
                    result = subprocess.run([sys.executable, ROOT / "scripts/lint/check.py", path],
                                            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
                    self.assertNotEqual(result.returncode, 0, result.stdout)
                    self.assertIn(diagnostic, result.stdout)


if __name__ == "__main__":
    unittest.main()
