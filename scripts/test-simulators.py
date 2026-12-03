#!/usr/bin/env python3
"""Run UI tests only on newly created disposable devices."""
import argparse
import json
from pathlib import Path
import platform
import signal
import subprocess
import sys
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[1]
SIM = ["xcrun", "simctl"]


def test_scan_name(udid):
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    with tempfile.TemporaryDirectory(prefix="wireguard-qr-") as scratch:
        probe = Path(scratch) / "scan-name"
        subprocess.run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-target",
                        f"{platform.machine()}-apple-ios15.0-simulator", "-sdk", sdk,
                        ROOT / "Sources/WireGuardApp/UI/iOS/ViewController/QRScanViewController.swift",
                        ROOT / "Tests/QRCode/ScanName.swift", "-o", probe], check=True)
        subprocess.run(SIM + ["spawn", udid, probe], check=True, timeout=60)


def test_family(family, runtimes):
    for runtime in runtimes:
        models = runtime["supportedDeviceTypes"]
        if family == "ipad":
            models = sorted(models, key=lambda item: not item["name"].startswith(("iPad (", "iPad mini")))
        elif family == "iphone":
            models = sorted(models, key=lambda item: "Pro" in item["name"] or "Max" in item["name"])
        for model in models:
            name = model["name"]
            if ((family == "duo" and name == "iPhone Duo") or
                (family == "ipad" and name.startswith("iPad")) or
                (family == "iphone" and name.startswith("iPhone") and "Duo" not in name)):
                break
        else:
            continue
        break
    else:
        print(f"::warning::SKIP {family}: no compatible installed iOS simulator runtime.", flush=True)
        return False
    udid = subprocess.check_output(SIM + ["create", f"WireGuard-test-{uuid.uuid4().hex[:10]}",
                                          model["identifier"], runtime["identifier"]], text=True).strip()
    uuid.UUID(udid)
    print(f"Testing {name} on {runtime['name']} ({udid})", flush=True)
    try:
        subprocess.run(SIM + ["bootstatus", udid, "-b"], check=True, timeout=420)
        if family == "iphone":
            test_scan_name(udid)
            subprocess.run([ROOT / "scripts/test-dns.sh", udid], check=True)
        subprocess.run(SIM + ["install", udid, ROOT / ".build/apple/simulator/WireGuard.app"], check=True)
        if family == "iphone":
            subprocess.run([ROOT / "scripts/test-dns.sh", udid], check=True)
        if family == "ipad":
            subprocess.run(SIM + ["ui", udid, "content_size", "accessibility-large"], check=True)
        subprocess.run([ROOT / "scripts/test-interface.sh", udid], check=True)
        if family == "duo":
            print("::warning::Duo rotation tested. Hinge transitions require the Device Hub pose controls.", flush=True)
    finally:
        subprocess.run(SIM + ["shutdown", udid], check=False, timeout=90)
        subprocess.run(SIM + ["delete", udid], check=True, timeout=90)
    return True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("families", choices=["all", "iphone", "ipad", "duo"], nargs="?", default="all")
    options = parser.parse_args()
    families = ["iphone", "ipad", "duo"] if options.families == "all" else [options.families]
    tested = False
    failures = []
    for family in families:
        data = json.loads(subprocess.check_output(SIM + ["list", "runtimes", "--json"]))
        runtimes = sorted((r for r in data["runtimes"] if r["isAvailable"] and r["name"].startswith("iOS ")),
                          key=lambda r: tuple(map(int, r["version"].split("."))), reverse=True)
        try:
            if test_family(family, runtimes):
                tested = True
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"{family} failed: {error}", file=sys.stderr, flush=True)
            failures.append(family)
    if failures:
        print("Failed simulator families: " + ", ".join(failures), file=sys.stderr)
        return 1
    return 0 if tested else 77


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    sys.exit(main())
