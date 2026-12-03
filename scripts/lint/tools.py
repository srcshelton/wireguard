# SPDX-License-Identifier: MIT
"""Fetch upstream macOS linter releases by digest. Extract only the named executable."""
import hashlib
import platform
import shutil
import subprocess
import sys
import sysconfig
import tarfile
import tempfile
import urllib.request
import zipfile
from pathlib import Path


def yamllint(stage):
    lock = Path("scripts/lint/yaml-requirements.txt")
    key = hashlib.sha256(lock.read_bytes()).hexdigest()[:16]
    cache = Path(".build/lint-downloads") / f"yaml-{sysconfig.get_config_var('SOABI')}-{platform.machine()}-{key}"
    cache.parent.mkdir(parents=True, exist_ok=True)
    pip = [sys.executable, "-m", "pip", "--isolated", "--disable-pip-version-check", "--no-cache-dir"]
    options = ["--require-hashes", "--no-deps", "--only-binary=:all:", "-r", str(lock)]
    if not cache.exists():
        with tempfile.TemporaryDirectory(dir=cache.parent) as scratch:
            wheels = Path(scratch) / "wheels"
            subprocess.run([*pip, "download", "--index-url", "https://pypi.org/simple", "--dest", wheels,
                            *options], check=True)
            try:
                wheels.rename(cache)
            except OSError:
                if not cache.is_dir():
                    raise
    packages = stage / "python"
    subprocess.run([*pip, "install", "--quiet", "--no-index", "--find-links", cache, "--ignore-installed",
                    "--target", packages, *options], check=True)
    return packages


def releases():
    arm = platform.machine() == "arm64"
    apple = "aarch64" if arm else "x86_64"
    action_arch = "arm64" if arm else "amd64"
    return {
        "swiftlint": ("realm/SwiftLint", "0.65.1", "portable_swiftlint.zip", "swiftlint",
                      "c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0"),
        "actionlint": ("rhysd/actionlint", "v1.7.12", f"actionlint_1.7.12_darwin_{action_arch}.tar.gz", "actionlint",
                       "aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f" if arm else
                       "5b44c3bc2255115c9b69e30efc0fecdf498fdb63c5d58e17084fd5f16324c644"),
        "shellcheck": ("koalaman/shellcheck", "v0.11.0", f"shellcheck-v0.11.0.darwin.{apple}.tar.xz",
                       "shellcheck-v0.11.0/shellcheck",
                       "56affdd8de5527894dca6dc3d7e0a99a873b0f004d7aabc30ae407d3f48b0a79" if arm else
                       "3c89db4edcab7cf1c27bff178882e0f6f27f7afdf54e859fa041fca10febe4c6"),
        "ruff": ("astral-sh/ruff", "0.17.6", f"ruff-{apple}-apple-darwin.tar.gz", f"ruff-{apple}-apple-darwin/ruff",
                 "72a886253072cd1bb6a5978a33a5a7add848ee315a8b0f1589f164a11c26328d" if arm else
                 "5e554db9c2663e1b84911446cab0a9fd4aa6d9a14dc751a4869d2f92209dcb70"),
    }


def verify(path, expected):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    if digest.hexdigest() != expected:
        raise ValueError(f"{path}: linter archive SHA-256 mismatch")


def executable(name, stage):
    binary = stage / name
    if binary.exists():
        return binary
    repo, tag, asset, member, sha = releases()[name]
    cache = Path(".build/lint-downloads")
    cache.mkdir(parents=True, exist_ok=True)
    archive = cache / sha
    if not archive.exists():
        url = f"https://github.com/{repo}/releases/download/{tag}/{asset}"
        print(f"Downloading {name} {tag}", flush=True)
        with tempfile.TemporaryDirectory(dir=cache) as scratch:
            partial = Path(scratch) / "download"
            with urllib.request.urlopen(url, timeout=60) as response, partial.open("wb") as output:
                shutil.copyfileobj(response, output)
            verify(partial, sha)
            partial.replace(archive)
    else:
        verify(archive, sha)
    if asset.endswith(".zip"):
        with zipfile.ZipFile(archive) as bundle, bundle.open(member) as source, binary.open("wb") as output:
            shutil.copyfileobj(source, output)
    else:
        with tarfile.open(archive) as bundle:
            entry = bundle.getmember(member)
            if not entry.isfile():
                raise ValueError(f"{asset}: {member} is not a regular file")
            with bundle.extractfile(entry) as source, binary.open("wb") as output:
                shutil.copyfileobj(source, output)
    binary.chmod(0o700)
    return binary
