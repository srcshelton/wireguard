#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Package the verified Apple product and bind its receipt to the archive."""
import argparse
import fcntl
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

import apple_build as apple


def package(profile):
    directory = apple.OUT / profile
    with (directory / "build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        status = directory / "signing-status.json"
        record = json.loads(status.read_bytes())
        if record.get("profile") != profile or record.get("signing") not in (
                "apple-verified", "local-explicit", "local-credentials-unavailable"):
            raise ValueError("packaging requires a successful signing receipt for the selected profile")
        product = apple.ROOT / record["artifact"]
        if product.parent != directory or product.name not in ("WireGuard.app", "WireGuard.xcarchive"):
            raise ValueError("unexpected build product in signing receipt")
        bundle = product if product.suffix == ".app" else product / "Products/Applications/WireGuard.app"
        apple.run("codesign", "--verify", "--all-architectures", "--deep", "--strict", bundle)
        if apple.product_identity(bundle) != record.get("productIdentity"):
            raise ValueError("product differs from signing receipt; rebuild before packaging")
        with tempfile.TemporaryDirectory(dir=directory) as tmp:
            stage = Path(tmp)
            archive = stage / f"WireGuard-{profile}.zip"
            licence = stage / "COPYING"
            shutil.copyfile(apple.ROOT / "COPYING", licence)
            apple.run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", product, archive)
            with zipfile.ZipFile(archive, "a") as zipped:
                zipped.write(status, status.name)
                zipped.write(licence, licence.name)
            manifest = stage / "SHA256SUMS"
            manifest.write_text("".join(f"{apple.sha256(path)}  {path.name}\n" for path in (archive, status, licence)))
            # Publish the manifest last. Readers can verify the complete set even across a rebuild.
            archive.replace(directory / archive.name)
            licence.replace(directory / licence.name)
            manifest.replace(directory / manifest.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", choices=apple.PROFILES)
    try:
        package(parser.parse_args().profile)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")
