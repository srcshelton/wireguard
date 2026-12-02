#!/usr/bin/env python3
"""Run one trusted hosted signing build with temporary keychain and profiles."""
import base64
import contextlib
import os
from pathlib import Path
import plistlib
import secrets
import shlex
import signal
import subprocess
import sys
import tempfile
import uuid


def security(*args, capture=False):
    p = subprocess.run(["security", *args], stdout=subprocess.PIPE if capture else subprocess.DEVNULL)
    if p.returncode:
        # The security arguments may contain passwords.
        raise RuntimeError("security " + args[0] + " failed")
    return p.stdout


def obtain(name):
    value = os.environ.pop(name, "")
    if not value:
        raise ValueError("missing " + name)
    return value


def interrupted(_number, _frame):
    raise KeyboardInterrupt


def main(profile, purpose):
    if os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
        raise ValueError("use an ephemeral hosted runner; local builds use the configured Xcode keychain")
    if profile not in ("ios", "modern", "legacy") or purpose not in ("development", "app-store"):
        raise ValueError("unsupported signing scope")
    os.umask(0o077)
    signal.signal(signal.SIGTERM, interrupted)
    with tempfile.TemporaryDirectory() as tmp, contextlib.ExitStack() as cleanup:
        tmp = Path(tmp)
        cert = tmp / "signing.p12"
        cert.write_bytes(base64.b64decode(obtain("APPLE_CERTIFICATE_BASE64"), validate=True))
        password = obtain("APPLE_CERTIFICATE_PASSWORD")
        key_pass = secrets.token_hex(32)
        keychain = str(tmp / "build.keychain-db")
        old = shlex.split(security("list-keychains", "-d", "user", capture=True).decode())
        security("create-keychain", "-p", key_pass, keychain)
        cleanup.callback(security, "delete-keychain", keychain)
        security("set-keychain-settings", "-lut", "3600", keychain)
        security("unlock-keychain", "-p", key_pass, keychain)
        security("import", str(cert), "-k", keychain, "-P", password, "-T", "/usr/bin/codesign")
        cert.unlink()
        security("set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", key_pass, keychain)
        security("list-keychains", "-d", "user", "-s", keychain, *old)
        cleanup.callback(security, "list-keychains", "-d", "user", "-s", *old)
        dest = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
        dest.mkdir(parents=True, exist_ok=True)
        for kind in ("APP", "EXTENSION", "HELPER"):
            secret = "APPLE_" + kind + "_PROFILE_BASE64"
            if kind == "HELPER" and profile == "ios":
                if os.environ.pop(secret, ""):
                    raise ValueError("unexpected macOS helper profile in iOS environment")
                continue
            if kind == "HELPER" and not os.environ.get(secret):
                continue
            raw = base64.b64decode(obtain(secret), validate=True)
            staged = tmp / kind
            staged.write_bytes(raw)
            data = plistlib.loads(security("cms", "-D", "-i", str(staged), capture=True))
            uid = str(uuid.UUID(data["UUID"])).upper()
            suffix = ".mobileprovision" if profile == "ios" else ".provisionprofile"
            installed = dest / (uid + suffix)
            with installed.open("xb") as f:
                cleanup.callback(installed.unlink)
                f.write(raw)
            os.environ["WG_" + kind + "_PROFILE"] = uid
        os.environ["WG_SIGN_IDENTITY"] = "Apple Distribution" if purpose == "app-store" else "Apple Development"
        args = [sys.executable, "scripts/apple_build.py", profile, "--signing", "required"]
        if purpose == "app-store":
            args.append("--release")
        subprocess.run(args, check=True)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except (ValueError, OSError, RuntimeError, subprocess.CalledProcessError) as e:
        sys.exit(str(e))
