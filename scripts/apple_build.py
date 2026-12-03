#!/usr/bin/env python3
"""Build an isolated Xcode product and qualify its embedded executables."""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / ".build/apple"
XCODE = "Xcode 27.2\nBuild version 27B52"
PROFILES = {
    "preview": ("macosx", "13.0", (platform.machine(),)),
    "modern": ("macosx", "13.0", ("arm64", "x86_64")),
    "legacy": ("macosx", "12.0", ("x86_64",)),
    "legacy-preview": ("macosx", "12.0", ("x86_64",)),
    "ios": ("iphoneos", "15.0", ("arm64",)),
    "simulator": ("iphonesimulator", "15.0", ("arm64", "x86_64")),
}
PREVIEW_PROFILES = {"preview", "legacy-preview", "simulator"}


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def capture(*args):
    return subprocess.check_output(args, cwd=ROOT)


def read(*args):
    return capture(*args).decode().strip()


def signing(mode, config, profile, release):
    if release and (mode != "required" or profile in PREVIEW_PROFILES):
        raise ValueError("release requires an Apple-signed production target")
    if mode == "adhoc":
        return "local-explicit"
    if not any(config.values()) and mode == "auto":
        return "local-credentials-unavailable"
    if profile in PREVIEW_PROFILES:
        raise ValueError("select local signing for preview or simulator")
    missing = sorted(key for key, value in config.items() if not value and key != "WG_HELPER_PROFILE")
    if missing:
        raise ValueError("incomplete signing configuration: " + ", ".join(missing))
    required_identity = "Apple Distribution" if release else "Apple Development"
    if config["WG_SIGN_IDENTITY"] != required_identity:
        raise ValueError("this build requires " + required_identity)
    return "apple-verified"


def executable(bundle):
    contents = bundle / "Contents" if (bundle / "Contents").is_dir() else bundle
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    binary = contents / "MacOS" if contents != bundle else bundle
    return contents, info, binary / info["CFBundleExecutable"]


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def product_identity(bundle):
    _, info, binary = executable(bundle)
    return dict(version=info["CFBundleShortVersionString"], build=info["CFBundleVersion"],
                executableSHA256=sha256(binary))


def signed_entitlements(bundle, arch):
    xml = capture("codesign", "-d", "--arch", arch, "--entitlements", "-", "--xml", bundle)
    return plistlib.loads(xml)


def verify_profile(bundle, expected_id, cfg, release, helper, arch):
    contents, info, _ = executable(bundle)
    if info["CFBundleIdentifier"] != expected_id:
        raise ValueError("unexpected bundle identifier")
    filename = "embedded.provisionprofile" if contents != bundle else "embedded.mobileprovision"
    signed = signed_entitlements(bundle, arch)
    team = cfg["WG_TEAM_ID"]
    run("codesign", "--verify", "-R", f'=anchor apple generic and certificate leaf[subject.OU] = "{team}"', bundle)
    group = ("group." if contents == bundle else team + ".group.") + cfg["WG_APP_ID"]
    groupkey = "com.apple.security.application-groups"
    if group not in signed.get(groupkey, []):
        raise ValueError("missing shared app group entitlement")
    if helper and not (contents / filename).exists() and not cfg.get("WG_HELPER_PROFILE"):
        # A Mac helper using only its team-prefixed app group and sandbox
        # entitlements can be signed without a provisioning profile.
        return
    profile = plistlib.loads(capture("security", "cms", "-D", "-i", contents / filename))
    issued = profile["Entitlements"]
    if team not in profile["TeamIdentifier"] or profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        raise ValueError("wrong profile team or expired profile")
    if release and (profile.get("ProvisionedDevices") or profile.get("ProvisionsAllDevices") or
                    signed.get("get-task-allow") or signed.get("com.apple.security.get-task-allow")):
        raise ValueError("App Store submission requires distribution provisioning")
    if not release and not profile.get("ProvisionedDevices"):
        raise ValueError("expected a development profile with registered devices")
    appkey = "com.apple.application-identifier" if contents != bundle else "application-identifier"
    appid = signed.get(appkey)
    if appid != issued.get(appkey) or appid not in [prefix + "." + expected_id for prefix in profile["ApplicationIdentifierPrefix"]]:
        raise ValueError("provisioning application identifier mismatch")
    if contents == bundle and group not in issued.get(groupkey, []):
        raise ValueError("profile does not authorize iOS app group")
    nek = "com.apple.developer.networking.networkextension"
    if not helper and any("packet-tunnel-provider" not in ent.get(nek, []) for ent in (issued, signed)):
        raise ValueError("packet tunnel entitlement missing from signature or profile")
    if contents == bundle and expected_id == cfg["WG_APP_ID"] and not all(
            e.get("com.apple.developer.networking.wifi-info") for e in (issued, signed)):
        raise ValueError("Wi-Fi information capability missing")
    if leaf_certificate(bundle) not in profile["DeveloperCertificates"]:
        raise ValueError("signature certificate is absent from the profile")


def leaf_certificate(bundle):
    with tempfile.TemporaryDirectory() as tmp:
        prefix = Path(tmp) / "cert"
        run("codesign", "-d", "--extract-certificates=" + str(prefix), bundle)
        return Path(str(prefix) + "0").read_bytes()


def verify_bundle(bundle, archs, sdk, deployment):
    run("codesign", "--verify", "--strict", "--verbose=2", bundle)
    _, _, binary = executable(bundle)
    if set(read("lipo", "-archs", binary).split()) != set(archs):
        raise ValueError(f"unexpected architectures in {bundle}")
    expected_platform = {"macosx": "MACOS", "iphoneos": "IOS", "iphonesimulator": "IOSSIMULATOR"}[sdk]
    for arch in archs:
        version = read("xcrun", "vtool", "-arch", arch, "-show-build", binary)
        if not re.search(r"^\s*platform\s+" + expected_platform + r"$", version, re.M):
            raise ValueError(f"unexpected platform for {binary} ({arch})")
        if not re.search(r"^\s*minos\s+" + re.escape(deployment) + r"$", version, re.M):
            raise ValueError(f"unexpected minimum OS for {binary} ({arch})")


def write_status(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n")


def build_locked(profile, mode, release):
    sdk, deployment, archs = PROFILES[profile]
    mac = sdk == "macosx"
    compiler_profile = "legacy" if profile.startswith("legacy") else "modern"
    cfg = {k: os.environ.get(k, "") for k in ("WG_TEAM_ID", "WG_APP_ID", "WG_SIGN_IDENTITY",
                                              "WG_APP_PROFILE", "WG_EXTENSION_PROFILE")}
    if mac:
        cfg["WG_HELPER_PROFILE"] = os.environ.get("WG_HELPER_PROFILE", "")
    output = OUT / profile
    output.mkdir(parents=True, exist_ok=True)
    status = output / "signing-status.json"
    record = dict(profile=profile, signing="failed", provisioning="unverified", notarisation="not-performed")
    write_status(status, record)
    selection = signing(mode, cfg, profile, release)
    apple = selection == "apple-verified"
    if read("xcodebuild", "-version") != XCODE:
        raise ValueError("select Xcode 27.2 build 27B52 using DEVELOPER_DIR")
    versions = json.loads((ROOT / "scripts/go-bridge/versions.json").read_text())
    go_version = versions[compiler_profile]
    go = shutil.which(os.environ.get("GO_BINARY", "go"))
    if not go:
        raise ValueError("Go compiler not found; set GO_BINARY")
    go = str(Path(go).resolve())
    os.environ["GOTOOLCHAIN"] = "local"
    if read(go, "env", "GOVERSION") != go_version:
        raise ValueError(f"set GO_BINARY to {go_version} for {profile}")
    record.update(revision=read("git", "rev-parse", "HEAD"), dirty=bool(read("git", "status", "--porcelain")),
                  go=go_version, xcode=XCODE.splitlines(), sdk=read("xcrun", "--sdk", sdk, "--show-sdk-version"),
                  architectures=archs, minimum=deployment)
    record["engine"] = read(sys.executable, str(ROOT / "scripts/go-bridge/build.py"), "engine-id")
    if release and record["dirty"]:
        raise ValueError("a release archive requires a clean checkout")
    name = cfg["WG_APP_ID"] if apple else "org.example.wireguard." + ("preview" if profile in PREVIEW_PROFILES else "local")
    derived = output / ("DerivedData-apple" if apple else "DerivedData-local")
    destination = {"macosx": "macOS", "iphonesimulator": "iOS Simulator", "iphoneos": "iOS"}[sdk]
    args = ["xcodebuild", "-project", "WireGuard.xcodeproj", "-scheme", "WireGuardmacOS" if mac else "WireGuardiOS",
            "-configuration", "Release", "-sdk", sdk, "-destination", "generic/platform=" + destination,
            "-derivedDataPath", derived, "-disableAutomaticPackageResolution",
            "ONLY_ACTIVE_ARCH=NO", "ARCHS=" + " ".join(archs),
            ("MACOSX" if mac else "IPHONEOS") + "_DEPLOYMENT_TARGET=" + deployment,
            "APP_ID_MACOS=" + name, "APP_ID_IOS=" + name, "GO_BINARY=" + go,
            "WG_PROFILE=" + compiler_profile]
    if mac:
        args.extend(["WG_SOURCE_REVISION=" + record["revision"],
                     "WG_SOURCE_MODIFIED=" + ("YES" if record["dirty"] else "NO")])
    if profile in PREVIEW_PROFILES:
        args.append("SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) WG_PREVIEW")
    if mac and release:
        args.append("SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) WG_APP_STORE")
    if apple:
        args.extend(["CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=" + cfg["WG_SIGN_IDENTITY"],
                     "DEVELOPMENT_TEAM=" + cfg["WG_TEAM_ID"]])
        args.extend(k + "=" + v for k, v in cfg.items() if k.endswith("_PROFILE"))
    else:
        args.extend(["CODE_SIGNING_ALLOWED=NO", "DEVELOPMENT_TEAM=LOCALBUILD"])
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        stage = Path(tmp)
        if release:
            archive = stage / "WireGuard.xcarchive"
            run(*args, "-archivePath", archive, "archive")
            bundle = archive / "Products/Applications/WireGuard.app"
            product = archive
        else:
            run(*args, "build")
            folder = "Release" if mac else "Release-" + sdk
            source = derived / "Build/Products" / folder / "WireGuard.app"
            bundle = stage / "WireGuard.app"
            run("ditto", source, bundle)
            product = bundle
        contents, info, _ = executable(bundle)
        if mac and (info.get("WGSourceRevision") != record["revision"] or
                    info.get("WGSourceModified") != ("YES" if record["dirty"] else "NO")):
            raise ValueError("bundle source revision differs from the build receipt")
        ext = contents / "PlugIns/WireGuardNetworkExtension.appex"
        helper = contents / "Library/LoginItems/WireGuardLoginItemHelper.app"
        nested = [ext] + ([helper] if mac else [])
        for component in nested + [bundle]:
            if component == bundle and profile in PREVIEW_PROFILES:
                # Verify the compiled provider (and helper) before omitting
                # these services from the deliverable interactive preview.
                for service in nested:
                    shutil.rmtree(service)
            if not apple:
                command = ["codesign", "--force", "--sign", "-", "--timestamp=none"]
                if profile not in PREVIEW_PROFILES:
                    osname = "macOS" if mac else "iOS"
                    if component == ext:
                        template = ROOT / f"Sources/WireGuardNetworkExtension/WireGuardNetworkExtension_{osname}.entitlements"
                    elif component == helper:
                        template = ROOT / "Sources/WireGuardApp/UI/macOS/LoginItemHelper/LoginItemHelper.entitlements"
                    else:
                        template = ROOT / f"Sources/WireGuardApp/UI/{osname}/WireGuard.entitlements"
                    entitlements = stage / "local.entitlements"
                    entitlements.write_text(template.read_text().replace("$(APP_ID_MACOS)", name)
                                            .replace("$(APP_ID_IOS)", name).replace("$(DEVELOPMENT_TEAM)", "LOCALBUILD"))
                    command.extend(["--entitlements", entitlements])
                run(*command, component)
            verify_bundle(component, archs, sdk, deployment)
            if not apple:
                details = subprocess.check_output(["codesign", "-dv", component], stderr=subprocess.STDOUT)
                if b"Signature=adhoc" not in details.splitlines():
                    raise ValueError("local signature identity verification failed")
                if profile not in PREVIEW_PROFILES:
                    expected = plistlib.loads(entitlements.read_bytes())
                    for arch in archs:
                        if signed_entitlements(component, arch) != expected:
                            raise ValueError(f"local signature entitlements differ from target settings on {arch}")
            if apple:
                suffix = ".network-extension" if component == ext else ".login-item-helper" if component == helper else ""
                for arch in archs:
                    verify_profile(component, name + suffix, cfg, release, component == helper, arch)
                if component != bundle and leaf_certificate(component) != leaf_certificate(bundle):
                    raise ValueError("embedded code has a different signing certificate")
        run("codesign", "--verify", "--deep", "--strict", bundle)
        record["productIdentity"] = product_identity(bundle)
        final = output / product.name
        if final.exists():
            shutil.rmtree(final)
        product.rename(final)
    record.update(signing=selection, provisioning="verified" if apple else "absent", artifact=str(final.relative_to(ROOT)))
    write_status(status, record)
    if selection == "local-credentials-unavailable":
        print("::warning::Apple signing unavailable. Local signatures verified.")
    print(final)


def build(profile, mode, release):
    directory = OUT / profile
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        build_locked(profile, mode, release)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("profile", choices=PROFILES)
    parser.add_argument("--signing", choices=("auto", "required", "adhoc"), default=os.environ.get("SIGNING", "auto"))
    parser.add_argument("--release", action="store_true")
    options = parser.parse_args()
    try:
        build(options.profile, options.signing, options.release)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
