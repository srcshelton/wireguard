#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the provider-free iOS app and install it on one explicitly selected development device."""
import argparse
import datetime
import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

import apple_build as apple

ROOT = apple.ROOT
OUTPUT = apple.OUT / "device-preview"
SCHEME = "WireGuardDevicePreview"


def prepare_project(team, project_path):
    # Derive the signed target from the real app's build phases and settings.
    # Keeping only the app removes the provider from Xcode's provisioning plan.
    source = ROOT / "WireGuard.xcodeproj/project.pbxproj"
    project = plistlib.loads(apple.capture("plutil", "-convert", "xml1", "-o", "-", source))
    objects = project["objects"]
    root = objects[project["rootObject"]]
    app_id, = [key for key in root["targets"] if objects[key]["name"] == "WireGuardiOS"]
    app = objects[app_id]
    copy_phases = [key for key in app["buildPhases"] if objects[key]["isa"] == "PBXCopyFilesBuildPhase"]
    if [objects[key]["name"] for key in copy_phases] != ["Embed App Extensions"]:
        raise ValueError("review the changed iOS embed phases before building the device preview")
    dependencies = [objects[objects[key]["target"]]["name"] for key in app["dependencies"]]
    if dependencies != ["WireGuardNetworkExtensioniOS"]:
        raise ValueError("review the changed iOS target dependencies before building the device preview")
    app["buildPhases"] = [key for key in app["buildPhases"] if key not in copy_phases]
    app["dependencies"] = []
    root["targets"] = [app_id]
    root["attributes"]["TargetAttributes"] = {app_id: {"ProvisioningStyle": "Automatic"}}
    root["projectDirPath"] = os.path.relpath(ROOT, project_path.parent)
    app["name"] = SCHEME
    bundle_id = "org.example.wireguard.device-preview" + (".t" + team.lower() if team else "")
    for key in objects[app["buildConfigurationList"]]["buildConfigurations"]:
        settings = objects[key]["buildSettings"]
        settings.pop("CODE_SIGN_ENTITLEMENTS")
        settings.pop("PROVISIONING_PROFILE_SPECIFIER")
        settings.update(CODE_SIGN_STYLE="Automatic", CODE_SIGN_IDENTITY="Apple Development", DEVELOPMENT_TEAM=team,
                        PRODUCT_NAME="WireGuard Preview", PRODUCT_BUNDLE_IDENTIFIER=bundle_id,
                        SWIFT_ACTIVE_COMPILATION_CONDITIONS="$(inherited) WG_PREVIEW")
    project_path.mkdir(parents=True, exist_ok=True)
    destination = project_path / "project.pbxproj"
    data = plistlib.dumps(project)
    if not destination.exists() or destination.read_bytes() != data:
        destination.write_bytes(data)
    return bundle_id


def verify_signed(app, team, bundle_id, udid):
    apple.run("codesign", "--verify", "--strict", "-R",
              f'=anchor apple generic and certificate leaf[subject.OU] = "{team}"', app)
    profile = plistlib.loads(apple.capture("security", "cms", "-D", "-i", app / "embedded.mobileprovision"))
    signed = apple.signed_entitlements(app, "arm64")
    permitted = {"application-identifier", "com.apple.developer.team-identifier", "get-task-allow",
                 "keychain-access-groups", "com.apple.developer.default-data-protection"}
    allowed_ids = [prefix + "." + bundle_id for prefix in profile["ApplicationIdentifierPrefix"]]
    app_id = signed.get("application-identifier")
    authorized_id = profile["Entitlements"].get("application-identifier", "")
    id_matches = app_id == authorized_id or (authorized_id.endswith(".*") and app_id and app_id.startswith(authorized_id[:-1]))
    expires = profile["ExpirationDate"].replace(tzinfo=datetime.timezone.utc)
    if (set(signed) - permitted or app_id not in allowed_ids or not id_matches or team not in profile["TeamIdentifier"]
            or signed.get("com.apple.developer.team-identifier") != team or not signed.get("get-task-allow")
            or not profile["Entitlements"].get("get-task-allow") or udid.lower() not in
            {device.lower() for device in profile.get("ProvisionedDevices", [])}
            or expires <= datetime.datetime.now(datetime.timezone.utc)
            or any(group != app_id for group in signed.get("keychain-access-groups", []))
            or apple.leaf_certificate(app) not in profile["DeveloperCertificates"]):
        raise ValueError("the preview signature, registered device, identity or development profile did not match")
    return expires.isoformat()


def device_info(args, device):
    with tempfile.TemporaryDirectory() as directory:
        result = Path(directory) / "result.json"
        subprocess.run(["xcrun", "devicectl", "device", "info", *args, "--device", device, "--timeout", "20",
                        "--json-output", result], check=True, stdout=subprocess.DEVNULL)
        return json.loads(result.read_bytes())["result"]


def check_device(device, bundle_id):
    info = device_info(["details"], device)
    if (info["hardwareProperties"]["reality"] != "physical" or info["connectionProperties"]["pairingState"] != "paired"
            or info["deviceProperties"]["developerModeStatus"] != "enabled"):
        raise ValueError("choose a paired physical iOS device with Developer Mode enabled")
    apps = device_info(["apps", "--bundle-id", bundle_id], device)["apps"]
    if any(app.get("name") != "WireGuard Preview" for app in apps):
        raise ValueError("a different app already uses the preview identifier on this device")
    return info["hardwareProperties"]["udid"]


def run_preview(options):
    install = options.command == "install"
    team = options.team
    if team and not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise ValueError("provide a ten-character development team ID")
    if install and (not team or not options.device):
        raise ValueError("set PREVIEW_TEAM and DEVICE (the physical iPhone UDID)")
    if options.provision and not install:
        raise ValueError("provisioning updates are available only for an explicit device installation")
    if apple.read("xcodebuild", "-version") != apple.XCODE:
        raise ValueError("select the pinned Xcode 27.2 with DEVELOPER_DIR")
    project_path = OUTPUT / ("DevicePreview.xcodeproj" if install else "LocalPreview.xcodeproj")
    bundle_id = prepare_project(team, project_path)
    udid = check_device(options.device, bundle_id) if install else None
    receipt_path = OUTPUT / ("development-status.json" if install else "signing-status.json")
    receipt = dict(profile="device-preview", revision=apple.read("git", "rev-parse", "HEAD"),
                   dirty=bool(apple.read("git", "status", "--porcelain")), signing="failed", provisioning="unverified",
                   architectures=["arm64"], minimum="15.0", sdk=apple.read("xcrun", "--sdk", "iphoneos", "--show-sdk-version"),
                   xcode=apple.XCODE.splitlines(), provider=False)
    if install:
        receipt.update(installed=False, launched=False)
    apple.write_status(receipt_path, receipt)
    derived = OUTPUT / ("DerivedData-development" if install else "DerivedData-local")
    destination = "id=" + options.device if install else "generic/platform=iOS"
    command = ["xcodebuild", "-project", project_path, "-scheme", SCHEME, "-configuration", "Release", "-sdk", "iphoneos",
               "-derivedDataPath", derived, "-destination", destination, "-disableAutomaticPackageResolution",
               "ONLY_ACTIVE_ARCH=NO", "ARCHS=arm64", "IPHONEOS_DEPLOYMENT_TARGET=15.0"]
    if options.provision:
        command.extend(["-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration"])
    if not install:
        command.append("CODE_SIGNING_ALLOWED=NO")
    apple.run(*command, "build")
    app = derived / "Build/Products/Release-iphoneos/WireGuard Preview.app"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if (info["CFBundleIdentifier"] != bundle_id or info["CFBundleDisplayName"] != "WireGuard Preview"
            or any(app.rglob("*.appex")) or (app / "PlugIns").exists()):
        raise ValueError("device preview contains an unexpected identity or embedded extension")
    if install:
        receipt["expiry"] = verify_signed(app, team, bundle_id, udid)
        receipt.update(signing="apple-development-verified", provisioning="verified")
    else:
        apple.run("codesign", "--force", "--sign", "-", "--timestamp=none", app)
        if apple.capture("codesign", "-d", "--entitlements", "-", app).strip() or (app / "embedded.mobileprovision").exists():
            raise ValueError("unexpected entitlements or profile in the local device preview")
        receipt.update(signing="local-explicit", provisioning="absent")
    apple.verify_bundle(app, ["arm64"], "iphoneos", "15.0")
    apple.run("codesign", "--verify", "--deep", "--strict", app)
    receipt.update(artifact=str(app.relative_to(ROOT)), bundleIdentifier=bundle_id)
    apple.write_status(receipt_path, receipt)
    print(app, flush=True)
    if install:
        apple.run("xcrun", "devicectl", "device", "install", "app", "--device", options.device, "--timeout", "90", app)
        if not device_info(["apps", "--bundle-id", bundle_id], options.device)["apps"]:
            raise ValueError("CoreDevice did not report the installed preview")
        receipt["installed"] = True
        apple.write_status(receipt_path, receipt)
        apple.run("xcrun", "devicectl", "device", "process", "launch", "--device", options.device, "--timeout", "30", bundle_id)
        receipt["launched"] = True
        apple.write_status(receipt_path, receipt)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["build", "install"])
    parser.add_argument("--team", default=os.environ.get("PREVIEW_TEAM", ""))
    parser.add_argument("--device", default=os.environ.get("DEVICE", ""))
    parser.add_argument("--provision", action="store_true")
    args = parser.parse_args()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    try:
        lock_path = OUTPUT / ("build.lock" if args.command == "install" else "local-build.lock")
        with lock_path.open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            run_preview(args)
    except (ValueError, OSError, subprocess.CalledProcessError) as failure:
        sys.exit(str(failure))
