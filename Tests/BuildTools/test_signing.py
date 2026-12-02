from pathlib import Path
import platform
import plistlib
import subprocess
import tempfile
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import apple_build


class SigningPolicyTests(unittest.TestCase):
    def setUp(self):
        self.config = dict(WG_TEAM_ID="team", WG_APP_ID="app", WG_SIGN_IDENTITY="Apple Development",
                           WG_APP_PROFILE="app", WG_EXTENSION_PROFILE="provider", WG_HELPER_PROFILE="helper")

    @unittest.skipUnless(sys.platform == "darwin", "requires Apple codesign")
    def test_reads_entitlements_from_a_locally_signed_executable(self):
        with tempfile.TemporaryDirectory() as tmp:
            binary = Path(tmp) / "probe"
            entitlements = Path(tmp) / "probe.entitlements"
            expected = {"com.apple.security.app-sandbox": True}
            entitlements.write_bytes(plistlib.dumps(expected))
            subprocess.run(["xcrun", "clang", "-x", "c", "-", "-o", binary],
                           input=b"int main(void) { return 0; }", check=True)
            subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", entitlements, binary], check=True)
            self.assertEqual(apple_build.signed_entitlements(binary, platform.machine()), expected)

    def test_modes(self):
        cases = [("auto", {}, "local-credentials-unavailable"), ("adhoc", self.config, "local-explicit"),
                 ("required", self.config, "apple-verified"), ("auto", self.config, "apple-verified")]
        for mode, config, expected in cases:
            with self.subTest(mode=mode, config=config):
                self.assertEqual(apple_build.signing(mode, config, "modern", False), expected)

    def test_partial_credentials(self):
        for key in self.config.keys() - {"WG_HELPER_PROFILE"}:
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                apple_build.signing("auto", dict(self.config, **{key: ""}), "modern", False)

    def test_release_gate(self):
        for mode, profile, overrides in [
                ("auto", "modern", {}), ("adhoc", "modern", {}), ("required", "modern", {}),
                ("required", "preview", {"WG_SIGN_IDENTITY": "Apple Distribution"}),
                ("required", "legacy-preview", {"WG_SIGN_IDENTITY": "Apple Distribution"}),
                ("required", "modern", {"WG_SIGN_IDENTITY": "Developer ID Application"})]:
            with self.subTest(mode=mode, profile=profile), self.assertRaises(ValueError):
                apple_build.signing(mode, dict(self.config, **overrides), profile, True)
        self.assertEqual(apple_build.signing("required", dict(self.config, WG_SIGN_IDENTITY="Apple Distribution"),
                                            "ios", True), "apple-verified")

    def test_sign_or_verify_failures_are_fatal(self):
        for command in (["codesign", "--sign", "-", "App"], ["codesign", "--verify", "App"]):
            with self.subTest(command=command), patch("subprocess.run") as run:
                run.side_effect = subprocess.CalledProcessError(1, command)
                with self.assertRaises(subprocess.CalledProcessError):
                    apple_build.run(*command)
                self.assertTrue(run.call_args.kwargs["check"])


class BuildFailureTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "darwin", "requires macOS system code signature")
    def test_extract_system_signature(self):
        self.assertGreater(len(apple_build.leaf_certificate("/usr/bin/curl")), 128)

    def test_failed_product_is_withheld(self):
        import json
        import plistlib
        import tempfile

        revision = "a" * 40
        for fail_arg in ("--sign", "--verify"):
            def mock_run(*args):
                if args[0] == "xcodebuild":
                    self.assertIn("WG_SOURCE_REVISION=" + revision, args)
                    self.assertIn("WG_SOURCE_MODIFIED=NO", args)
                if args[0] == "ditto":
                    contents = Path(args[2]) / "Contents"
                    (contents / "PlugIns/WireGuardNetworkExtension.appex").mkdir(parents=True)
                    (contents / "Library/LoginItems/WireGuardLoginItemHelper.app").mkdir(parents=True)
                    (contents / "Info.plist").write_bytes(plistlib.dumps({
                        "CFBundleExecutable": "WireGuard", "WGSourceRevision": revision, "WGSourceModified": "NO"}))
                if args[0] == "codesign" and fail_arg in args:
                    raise subprocess.CalledProcessError(1, ["codesign", fail_arg])

            values = {("xcodebuild", "-version"): apple_build.XCODE, ("git", "status", "--porcelain"): "",
                      ("git", "rev-parse", "HEAD"): revision}
            def mock_read(*args):
                return "go1.27.4" if args[-1] == "GOVERSION" else values.get(args, "test")

            with self.subTest(command=fail_arg), tempfile.TemporaryDirectory() as tmp:
                out = Path(tmp)
                with patch.object(apple_build, "OUT", out), patch.object(apple_build, "run", mock_run), \
                        patch.object(apple_build, "read", mock_read), patch("shutil.which", return_value="/bin/go"):
                    with self.assertRaises(subprocess.CalledProcessError):
                        apple_build.build("preview", "adhoc", False)
                self.assertEqual(json.loads((out / "preview/signing-status.json").read_text())["signing"], "failed")
                self.assertFalse((out / "preview/WireGuard.app").exists())
