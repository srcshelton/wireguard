# SPDX-License-Identifier: MIT
import datetime
import importlib.util
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
spec = importlib.util.spec_from_file_location("device_preview", ROOT / "scripts/device-preview.py")
preview = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preview)


class DevicePreviewTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "darwin", "requires the macOS Xcode project parser")
    def test_only_real_app_source_and_resources_are_built(self):
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp) / "Preview.xcodeproj"
            with patch.object(preview, "PROJECT", project):
                bundle_id = preview.prepare_project("ABCDEFGHIJ")
            content = plistlib.loads((project / "project.pbxproj").read_bytes())
            root = content["objects"][content["rootObject"]]
            target, = [content["objects"][key] for key in root["targets"]]
            self.assertEqual(target["name"], "WireGuardDevicePreview")
            self.assertFalse(target["dependencies"])
            phases = [content["objects"][key] for key in target["buildPhases"]]
            self.assertNotIn("PBXCopyFilesBuildPhase", [p["isa"] for p in phases])
            self.assertTrue(any(p["isa"] == "PBXSourcesBuildPhase" and p["files"] for p in phases))
            configs = content["objects"][target["buildConfigurationList"]]["buildConfigurations"]
            for key in configs:
                settings = content["objects"][key]["buildSettings"]
                self.assertIn("WG_PREVIEW", settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"])
                self.assertNotIn("CODE_SIGN_ENTITLEMENTS", settings)
                self.assertEqual(settings["PRODUCT_BUNDLE_IDENTIFIER"], bundle_id)
            self.assertEqual(bundle_id, "org.example.wireguard.device-preview.tabcdefghij")

    def test_signed_preview_rejects_wrong_device_or_extra_capability(self):
        team = "ABCDEFGHIJ"
        bundle_id = "org.example.wireguard.device-preview.tabcdefghij"
        app_id = team + "." + bundle_id
        cert = b"test-certificate"
        profile = dict(Entitlements={"application-identifier": team + ".*", "get-task-allow": True},
                       DeveloperCertificates=[cert], ProvisionedDevices=["REGISTERED"], TeamIdentifier=[team],
                       ApplicationIdentifierPrefix=[team], ExpirationDate=datetime.datetime(2090, 1, 1))
        signed = {"application-identifier": app_id, "get-task-allow": True,
                  "keychain-access-groups": [app_id], "com.apple.developer.team-identifier": team}
        with patch.object(preview.apple, "run"), patch.object(preview.apple, "capture", return_value=plistlib.dumps(profile)), \
                patch.object(preview.apple, "signed_entitlements", return_value=signed), \
                patch.object(preview.apple, "leaf_certificate", return_value=cert):
            self.assertIn("2090", preview.verify_signed(Path("Preview.app"), team, bundle_id, "registered"))
            with self.assertRaises(ValueError):
                preview.verify_signed(Path("Preview.app"), team, bundle_id, "other")
            signed["com.apple.developer.networking.networkextension"] = ["packet-tunnel-provider"]
            with self.assertRaises(ValueError):
                preview.verify_signed(Path("Preview.app"), team, bundle_id, "registered")
