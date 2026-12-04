#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the production Apple bridge with a private, patched Go compiler."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MODULE = ROOT / "Sources" / "WireGuardKitGo"
env = os.environ.copy()
env.update(GOTOOLCHAIN="local", GOENV="off", GOWORK="off", GOFLAGS="", GOAMD64="v1", GOARM64="v8.0", GOEXPERIMENT="")
env.pop("GOROOT", None)
os.chdir(MODULE)


def output(*args):
    return subprocess.check_output(args, env=env, text=True).strip()


def run(*args, **kwargs):
    subprocess.run(args, env=env, check=True, **kwargs)


def prepare(compiler, version, base):
    original = Path(output(compiler, "env", "GOROOT"))
    patch = HERE / (version + ".diff")
    digest = hashlib.sha256(patch.read_bytes()).hexdigest()[:16]
    base.mkdir(parents=True, exist_ok=True)
    dest = base / (version + "-" + digest)
    with (base / "prepare.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not dest.is_dir():
            with tempfile.TemporaryDirectory(dir=base) as stage:
                private = Path(stage) / "go"
                # Darwin cp -c clones file data where the volume permits it.
                run("/bin/cp", "-Rc", str(original), str(private))
                # Run outside a worktree to avoid git apply resolving the
                # containing project's index. BSD patch permits fuzz, git does not.
                files = [p for p in private.glob("src/runtime/sys_darwin*") if
                         p.name in ("sys_darwin.go", "sys_darwin_amd64.s", "sys_darwin_arm64.s")]
                for file in files:
                    file.chmod(file.stat().st_mode | 0o200)
                run("git", "--git-dir=/dev/null", "apply", "--no-index", "--check", str(patch), cwd=private)
                run("git", "--git-dir=/dev/null", "apply", "--no-index", str(patch), cwd=private)
                private.rename(dest)
    return dest


def engine_revision():
    match = re.search(r"^\s*golang\.zx2c4\.com/wireguard v[\d.]+-\d+-([0-9a-f]{12})$", (MODULE / "go.mod").read_text(), re.M)
    if not match:
        sys.exit("missing wireguard-go revision in go.mod")
    return match[1]


def engine_patch():
    return HERE / f"wireguard-{engine_revision()}.diff"


def patch_id():
    return hashlib.sha256(engine_patch().read_bytes()).hexdigest()


def prepare_engine(go, version, stage):
    module = "golang.zx2c4.com/wireguard"
    metadata = json.loads(output(go, "mod", "download", "-json", module))
    run(go, "mod", "verify")
    revision = engine_revision()
    if not metadata["Version"].endswith("-" + revision):
        sys.exit("downloaded engine differs from the module pin")
    patch = engine_patch()
    engine = stage / "engine"
    shutil.copytree(metadata["Dir"], engine, copy_function=shutil.copyfile)
    # The module cache is read-only. Apply the reviewed delta to a private copy.
    for directory in (engine / "conn", engine / "device"):
        directory.chmod(0o755)
    run("git", "--git-dir=/dev/null", "apply", "--no-index", "--check", str(patch), cwd=engine)
    run("git", "--git-dir=/dev/null", "apply", "--no-index", str(patch), cwd=engine)
    work = stage / "go.work"
    work.write_text(f"go {version.removeprefix('go')}\nuse {json.dumps(str(MODULE))}\n"
                    f"replace {module} {metadata['Version']} => ./engine\n")
    env["GOWORK"] = str(work)


def test_abi(legacy):
    arch = "x86_64" if legacy else os.uname().machine
    with tempfile.TemporaryDirectory() as stage:
        library = Path(stage) / "libwg-go.a"
        binary = Path(stage) / "abi"
        child_env = dict(env, ARCHS=arch, PLATFORM_NAME="macosx", DESTDIR=stage,
                         MACOSX_DEPLOYMENT_TARGET="12.0" if legacy else "13.0")
        subprocess.run([sys.executable, __file__, "build"], env=child_env, check=True)
        run("xcrun", "--sdk", "macosx", "clang", "-arch", arch, "-Wall", "-Wextra", "-Werror",
            "-I", str(MODULE), str(HERE / "abi.c"), str(library), "-framework", "CoreFoundation",
            "-framework", "Security", "-lresolv", "-o", str(binary))
        run(str(binary), engine_revision()[:7] + "+" + patch_id()[:12])
        target = f"{arch}-apple-macos{child_env['MACOSX_DEPLOYMENT_TARGET']}"
        run(str(ROOT / "scripts/test-adapter.sh"), str(library), target)


def main(action, stage):
    if action == "engine-id":
        print(engine_revision() + "+" + patch_id())
        return
    dest = Path(env.get("DESTDIR", env.get("CONFIGURATION_BUILD_DIR", MODULE / "out"))).resolve()
    library = dest / "libwg-go.a"
    header = dest / "wireguard-go-version.h"
    if action == "clean":
        for artifact in (library, header):
            if artifact.exists():
                artifact.unlink()
        return
    if action == "version-header":
        dest.mkdir(parents=True, exist_ok=True)
        header.write_text('#define WIREGUARD_GO_VERSION "' + engine_revision()[:8] + "+" + patch_id()[:12] + '"\n')
        return
    profile = env.get("WG_PROFILE", "modern")
    if profile not in ("modern", "legacy"):
        sys.exit("WG_PROFILE must be modern or legacy")
    platform = env.get("PLATFORM_NAME", "macosx")
    legacy = profile == "legacy"
    version = json.loads((HERE / "versions.json").read_text())[profile]
    compiler = env.get("GO_BINARY", "go")
    actual = output(compiler, "env", "GOVERSION")
    if actual != version:
        sys.exit(f"{profile} requires {version}, found {actual} from {compiler}")
    cache = Path(env.get("WG_GO_CACHE_ROOT", ROOT / ".build" / "wg-go")).resolve()
    base = cache / profile
    env.update(GOPATH=str(cache / "gopath"), GOMODCACHE=env.get("GOMODCACHE", str(cache / "mod")))
    prepare_engine(compiler, version, stage)
    if action == "test-upstream":
        packages = ["golang.zx2c4.com/wireguard/device", "golang.zx2c4.com/wireguard/conn"]
        run(compiler, "vet", "-mod=readonly", *packages)
        run(compiler, "test", "-mod=readonly", *packages)
        return
    goroot = prepare(compiler, version, base)
    go = str(goroot / "bin" / "go")
    env["GOROOT"] = str(goroot)
    if action in ("test", "test-network"):
        env["GOCACHE"] = str(base / "test-cache")
        if action == "test":
            test_abi(legacy)
            run(go, "test", "-mod=readonly", ".", "golang.zx2c4.com/wireguard/device", "golang.zx2c4.com/wireguard/conn")
        else:
            with tempfile.TemporaryDirectory() as tmp:
                binary = str(Path(tmp) / "utun.test")
                run(go, "test", "-mod=readonly", "-tags=splitdns", "-c", "-o", binary, ".")
                probe = str(Path(tmp) / "dns-record")
                run("xcrun", "--sdk", "macosx", "clang", "-Wall", "-Wextra", "-Werror",
                    str(HERE / "dns-record.c"), "-o", probe)
                run("sudo", "-n", binary, "-dns-record-probe=" + probe, "-test.run=^TestDarwin(UTUN|SplitDNS)$", "-test.v", "-test.timeout=10m", "--utun")
        return

    platforms = {"macosx": ("darwin", "macos"), "iphoneos": ("ios", "ios"), "iphonesimulator": ("ios", "ios")}
    goos, osname = platforms[platform]
    archs = env.get("ARCHS", "x86_64" if legacy else "arm64 x86_64").split()
    if legacy and (platform != "macosx" or archs != ["x86_64"]):
        sys.exit("Legacy requires macosx x86_64")
    if platform == "macosx":
        minimum = env.get("MACOSX_DEPLOYMENT_TARGET", "12.0" if legacy else "13.0")
    else:
        minimum = env.get("IPHONEOS_DEPLOYMENT_TARGET", "15.0")
    floor = 12 if legacy else 13 if platform == "macosx" else 12
    if int(minimum.split(".")[0]) < floor:
        sys.exit(f"{version} requires {osname} {floor} or newer")
    sdk = output("xcrun", "--sdk", platform, "--show-sdk-path")
    clang = output("xcrun", "--sdk", platform, "--find", "clang")
    sdk_version = output("xcrun", "--sdk", platform, "--show-sdk-build-version")
    scope = hashlib.sha256(json.dumps([str(goroot), sdk, sdk_version, output(clang, "--version"), minimum]).encode()).hexdigest()[:16]
    env.update(GOCACHE=str(base / ("build-cache-" + scope)), GOOS=goos, CGO_ENABLED="1", CC=clang)
    dest.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        archives = []
        for arch in archs:
            env["GOARCH"] = {"arm64": "arm64", "x86_64": "amd64"}[arch]
            target = arch + "-apple-" + osname + minimum + ("-simulator" if platform == "iphonesimulator" else "")
            flags = f'-target {target} -isysroot "{sdk}"'
            env.update(CGO_CFLAGS=flags, CGO_LDFLAGS=flags)
            archive = str(Path(tmp) / (arch + ".a"))
            print(f"Building {version} {target} SDK {sdk_version}", flush=True)
            run(go, "build", "-mod=readonly", "-buildvcs=false", "-trimpath", f"-ldflags=-w -X main.enginePatchID={patch_id()[:12]}", "-buildmode=c-archive", "-o", archive, ".")
            archives.append(archive)
        combined = Path(tmp) / "combined.a"
        run("xcrun", "lipo", "-create", *archives, "-output", str(combined))
        combined.replace(library)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="wireguard-engine-") as directory:
        main(sys.argv[1], Path(directory))
