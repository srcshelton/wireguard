#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Report upstream revisions and validate the Darwin patches against pinned sources."""
import base64
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MODULE = "golang.zx2c4.com/wireguard"
ENGINE = "https://git.zx2c4.com/wireguard-go"
GO = "https://go.googlesource.com/go"


def fetch(url):
    return subprocess.check_output(["curl", "--fail", "--silent", "--show-error", "--location",
                                    "--retry", "2", "--max-time", "25", url], timeout=85)


def git(*args, cwd=None):
    return subprocess.check_output(["git", *args], cwd=cwd, text=True, timeout=120).strip()


def full_commit(value):
    if not re.fullmatch(r"[0-9a-f]{40}", value):
        raise ValueError("unexpected Git object ID")
    return value


def engine_is_current():
    manifest = (ROOT / "Sources/WireGuardKitGo/go.mod").read_text()
    version = re.search(r"^\s*golang\.zx2c4\.com/wireguard (v[\d.]+-\d+-[0-9a-f]{12})$", manifest, re.M)
    if not version:
        raise ValueError("expected pinned wireguard-go pseudo-version in go.mod")
    origin = json.loads(fetch(f"https://proxy.golang.org/{MODULE}/@v/{version[1]}.info"))["Origin"]
    pinned = full_commit(origin["Hash"])
    if origin["VCS"] != "git" or origin["URL"].rstrip("/") != ENGINE or not version[1].endswith(pinned[:12]):
        raise ValueError("unexpected module origin or revision")
    current = full_commit(git("ls-remote", "--exit-code", ENGINE, "refs/heads/master").split()[0])
    print(f"WireGuard engine {version[1]}\n  pinned   {pinned}\n  upstream {current}")
    if pinned == current:
        return True
    with tempfile.TemporaryDirectory() as checkout:
        git("init", "-q", "--bare", checkout)
        git("fetch", "-q", "--no-tags", ENGINE, pinned, current, cwd=checkout)
        comparison = f"{pinned}..{current}"
        print("Changes since the pin:")
        print(git("log", "--format=%H %s", "--reverse", comparison, cwd=checkout))
        print("Changed paths in the resulting tree:")
        print(git("diff", "--stat", pinned, current, cwd=checkout))
    return False


def go_commit(version):
    payload = fetch(f"{GO}/+/refs/tags/{version}?format=JSON")
    if not payload.startswith(b")]}'\n"):
        raise ValueError("unexpected Gitiles JSON response")
    return full_commit(json.loads(payload[5:])["commit"])


def check_patch(version, commit):
    patch = HERE / (version + ".diff")
    # The generated full-index patch records the blob IDs of the exact inputs.
    entries = re.findall(r"^diff --git a/(src/runtime/[\w.]+) b/\1\nindex ([0-9a-f]{40})\.\.[0-9a-f]{40}",
                         patch.read_text(), re.M)
    expected = {f"src/runtime/sys_darwin{suffix}" for suffix in (".go", "_arm64.s", "_amd64.s")}
    if {path for path, _ in entries} != expected:
        raise ValueError(f"unexpected input files in {patch.name}")
    with tempfile.TemporaryDirectory() as stage:
        for path, blob_id in entries:
            source = base64.b64decode(fetch(f"{GO}/+/{commit}/{path}?format=TEXT"), validate=True)
            target = Path(stage) / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(source)
            if git("hash-object", str(target)) != blob_id:
                raise ValueError(f"{path} differs from {patch.name}'s recorded preimage")
        git("--git-dir=/dev/null", "apply", "--no-index", "--check", str(patch), cwd=stage)
    print(f"  patch    {patch.name} sha256 {hashlib.sha256(patch.read_bytes()).hexdigest()} (exact preimage verified)")


def main():
    current = engine_is_current()
    stable = {entry["version"].rsplit(".", 1)[0]: entry["version"]
              for entry in json.loads(fetch("https://go.dev/dl/?mode=json")) if entry["stable"]}
    for profile, version in json.loads((HERE / "versions.json").read_text()).items():
        pinned = go_commit(version)
        latest = stable.get(version.rsplit(".", 1)[0])
        print(f"{profile} compiler\n  pinned   {version} {pinned}")
        if latest:
            print(f"  upstream {latest} {pinned if latest == version else go_commit(latest)}")
        else:
            print("  upstream compiler series has left the supported release list")
        check_patch(version, pinned)
        current = current and version == latest
    if not current:
        print("Upstream changes require maintainer review and qualification.", file=sys.stderr)
    return 0 if current else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"Freshness check could not complete: {error}", file=sys.stderr)
        sys.exit(2)
