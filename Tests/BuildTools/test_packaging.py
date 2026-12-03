from pathlib import Path
import hashlib
import json
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import apple_build
import package_artifact


class PackagingTests(unittest.TestCase):
    def test_publish_and_detect_stale_products(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            output = root / ".build/apple"
            directory = output / "ios"
            app = directory / "WireGuard.app"
            app.mkdir(parents=True)
            (root / "COPYING").write_text("test licence")
            binary = app / "WireGuard"
            binary.write_bytes(b"test executable")
            info = {"CFBundleExecutable": "WireGuard", "CFBundleVersion": "28", "CFBundleShortVersionString": "1.1.0"}
            (app / "Info.plist").write_bytes(plistlib.dumps(info))
            status = directory / "signing-status.json"
            record = dict(profile="ios", signing="local-explicit", artifact=str(app.relative_to(root)),
                          productIdentity=apple_build.product_identity(app), revision="a" * 40)
            status.write_text(json.dumps(record))

            def run(*args):
                if args[0] == "ditto":
                    with zipfile.ZipFile(args[-1], "w") as archive:
                        archive.write(binary, "WireGuard.app/WireGuard")
                else:
                    self.assertEqual(args, ("codesign", "--verify", "--all-architectures", "--deep", "--strict", app))

            with patch.object(apple_build, "ROOT", root), patch.object(apple_build, "OUT", output), patch.object(apple_build, "run", run):
                package_artifact.package("ios")
                archive = directory / "WireGuard-ios.zip"
                with zipfile.ZipFile(archive) as zipped:
                    self.assertEqual(zipped.read("signing-status.json"), status.read_bytes())
                    self.assertEqual(zipped.read("COPYING"), (root / "COPYING").read_bytes())
                hashes = {name: digest for digest, name in (line.split() for line in (directory / "SHA256SUMS").read_text().splitlines())}
                self.assertEqual(set(hashes), {archive.name, status.name, "COPYING"})
                for name, expected in hashes.items():
                    self.assertEqual(expected, hashlib.sha256((directory / name).read_bytes()).hexdigest())
                binary.write_bytes(b"different executable")
                with self.assertRaisesRegex(ValueError, "differs from signing receipt"):
                    package_artifact.package("ios")
                self.assertEqual(apple_build.sha256(archive), hashes[archive.name])
                record["revision"] = "b" * 40
                status.write_text(json.dumps(record))
                self.assertNotEqual(apple_build.sha256(status), hashes[status.name])
