#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run repository lint on macOS with the Xcode and Go toolchains used by CI."""
import json
import os
import platform
import subprocess
import sys
import tempfile
from pathlib import Path
from xml.etree import ElementTree

from tools import executable, yamllint

ROOT = Path(__file__).resolve().parents[2]


def unique_members(pairs):
    result = {}
    for name, value in pairs:
        if name in result:
            raise ValueError(f"duplicate JSON key {name!r}")
        result[name] = value
    return result


def nonfinite(value):
    raise ValueError(f"{value} is not a JSON number")


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def lint(files, stage):
    def matching(*extensions):
        return [p for p in files if p.suffix in extensions]

    def check(label, paths, *command):
        if paths:
            print(f"{label} ({len(paths)} files)", flush=True)
            run(*command, *paths)

    json_files = matching(".json", ".xcstrings") + [p for p in files if p.name == "Package.resolved"]
    for path in json_files:
        try:
            json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_members, parse_constant=nonfinite)
        except ValueError as error:
            raise ValueError(f"{path}: {error}") from error

    for path in matching(".svg", ".storyboard", ".xcscheme", ".xcworkspacedata"):
        try:
            ElementTree.parse(path)
        except ElementTree.ParseError as error:
            raise ValueError(f"{path}: {error}") from error

    check("Apple property lists and strings", matching(".plist", ".entitlements", ".pbxproj", ".strings"),
          "/usr/bin/plutil", "-lint", "-s", "--")
    yaml = matching(".yaml", ".yml") + [p for p in files if p.name == ".yamllint"]
    if yaml:
        packages = yamllint(stage)
        print(f"yamllint ({len(yaml)} files)", flush=True)
        run(sys.executable, "-s", "-m", "yamllint", "--strict", "-c", ".yamllint", *yaml,
            env=dict(os.environ, PYTHONPATH=str(packages)))
    workflows = [p for p in yaml if p.parts[-3:-1] == (".github", "workflows")]
    if workflows:
        check("Actions workflow and embedded shell", workflows, executable("actionlint", stage),
              "-config-file", ".github/actionlint.yaml", "-pyflakes=", "-shellcheck", executable("shellcheck", stage))
    shell = matching(".sh", ".bash")
    for path in files:
        if path in shell or not os.access(path, os.X_OK):
            continue
        with path.open("rb") as stream:
            shebang = stream.readline(256)
            if shebang.startswith(b"#!") and any(os.path.basename(word) in (b"bash", b"sh")
                                                 for word in shebang[2:].split()):
                shell.append(path)
    if shell:
        check("ShellCheck", shell, executable("shellcheck", stage), "--severity=warning", "--")
    py = matching(".py")
    if py:
        check("Python", py, executable("ruff", stage), "check", "--isolated", "--no-cache", "--select", "E9,F", "--")
    go = matching(".go")
    if go:
        result = run("gofmt", "-l", *go, stdout=subprocess.PIPE, text=True)
        if result.stdout:
            raise ValueError("Run gofmt on:\n" + result.stdout.rstrip())
    swift = matching(".swift")
    if swift:
        check("Swift syntax", swift, "xcrun", "swiftc", "-frontend", "-parse", "-warnings-as-errors")
        check("SwiftLint", swift, executable("swiftlint", stage), "lint", "--no-cache", "--quiet", "--strict",
              "--config", ".swiftlint.yml", "--baseline", "scripts/lint/swiftlint-baseline.json")
    headers = matching(".h")
    if headers:
        run(sys.executable, "scripts/go-bridge/build.py", "version-header", env=dict(os.environ, DESTDIR=str(stage)))
        includes = [stage, "Sources/WireGuardKitC", "Sources/WireGuardKitGo", "Sources/Shared/Logging",
                    "Sources/WireGuardApp/UI/macOS/View", "Sources/WireGuardApp/ZipArchive/3rdparty/minizip"]
        for sdk, target in [("macosx", ["-mmacosx-version-min=12.0"]), ("iphoneos", ["-target", "arm64-apple-ios15.0"])]:
            print(f"Clang headers ({sdk}, {len(headers)} files)", flush=True)
            for header in headers:
                run("xcrun", "--sdk", sdk, "clang", *target, "-fsyntax-only", "-x", "objective-c",
                    "-Wall", "-Wextra", "-Werror", "-fmodules", f"-fmodules-cache-path={stage}/modules",
                    *[f"-I{p}" for p in includes], "-include", header, "/dev/null")
    native = matching(".c", ".m", ".mm", ".cpp")
    if native:
        clang = ["xcrun", "--sdk", "macosx", "clang", "-mmacosx-version-min=12.0", "-Wall", "-Wextra", "-Werror",
                 "-ISources/WireGuardKitC", "-ISources/WireGuardKitGo"]
        print(f"Clang diagnostics and static analysis ({len(native)} sources)", flush=True)
        for path in native:
            flags = ["-fobjc-arc"] if path.suffix in (".m", ".mm") else []
            run(*clang, *flags, "-fsyntax-only", path)
            run(*clang, *flags, "--analyze", "-Xanalyzer", "-analyzer-werror", "-Xanalyzer", "-analyzer-output=text", path)


def main():
    os.chdir(ROOT)
    if platform.system() != "Darwin" or platform.machine() not in ("arm64", "x86_64"):
        sys.exit("Repository lint requires macOS, Xcode and Go. CI runs make lint on its pinned Xcode worker.")
    if sys.argv[1:]:
        paths = [Path(name) for name in sys.argv[1:]]
    else:
        tracked = subprocess.check_output(["git", "ls-files", "-z"])
        paths = [Path(os.fsdecode(name)) for name in tracked.split(b"\0") if name]
        paths = [path for path in paths if path.is_file() and "3rdparty" not in path.parts]
    with tempfile.TemporaryDirectory() as stage:
        lint(paths, Path(stage))
    print("Lint passed.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as failure:
        sys.exit(f"{failure.cmd[0]} exited with status {failure.returncode}")
    except (ValueError, OSError) as failure:
        sys.exit(str(failure))
