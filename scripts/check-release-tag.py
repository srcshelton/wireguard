#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify the source identity consumed by the Mac fork's GitHub release check."""
import re
import subprocess
import sys
from pathlib import Path


def check(root, tag):
    config = (root / "Sources/WireGuardApp/Config/Version.xcconfig").read_text()
    values = dict(re.findall(r"^(VERSION_NAME|VERSION_ID)\s*=\s*([^\s]+)\s*$", config, re.MULTILINE))
    expected = f"{values['VERSION_NAME']}-{values['VERSION_ID']}"
    part = r"(?:0|[1-9][0-9]{0,8})"
    if not re.fullmatch(rf"{part}\.{part}\.{part}-{part}", tag) or tag != expected:
        raise ValueError(f"expected the release tag {expected}")
    def git(*args):
        return subprocess.check_output(["git", "-C", root, *args], text=True).strip()
    if git("status", "--porcelain"):
        raise ValueError("release preparation requires a clean checkout")
    head = git("rev-parse", "HEAD")
    if git("rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}") != head:
        raise ValueError(f"the tag {tag} does not point to this checkout")
    return head


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: scripts/check-release-tag.py <marketing-version>-<build>")
    try:
        print(check(Path(__file__).resolve().parents[1], sys.argv[1]))
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
