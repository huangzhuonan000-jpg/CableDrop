"""Signing and USB selection tests use synthetic identities and a temporary config."""
from contextlib import redirect_stderr, redirect_stdout
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import install
import settings


class ScriptTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.config = Path(self.temp.name) / "Config/Local.xcconfig"
        config = patch.object(settings, "CONFIG", self.config)
        config.start()
        self.addCleanup(config.stop)
        self.left = "A" * 10
        self.right = "B" * 10

    def setup_for(self, teams):
        with patch.object(settings, "development_identities", return_value=dict(enumerate(teams))), redirect_stdout(io.StringIO()):
            settings.setup()

    def test_prefix(self):
        self.assertNotEqual(settings.team_prefix(self.left), settings.team_prefix(self.right))
        self.setup_for([self.left])
        team, prefix = settings.configuration()
        self.assertEqual(team, self.left)
        self.assertEqual(prefix, "io.github.cabledrop." + team.lower())
        self.assertEqual(self.config.stat().st_mode & 0o777, 0o600)
        with self.assertRaises(settings.Problem):
            settings.team_prefix("../")

    def test_teams(self):
        with patch("builtins.input", side_effect=["wrong", "2"]):
            self.setup_for([self.left, self.right])
        self.assertEqual(settings.configuration()[0], self.right)
        self.config.write_text(f"DEVELOPMENT_TEAM = {self.right}\nCABLEDROP_BUNDLE_PREFIX = org.example.demo\n")
        with patch("builtins.input", return_value=""):
            self.setup_for([self.left, self.right])
        self.assertEqual(settings.configuration()[1], "org.example.demo")

    def test_no_identity(self):
        with self.assertRaises(settings.Problem):
            self.setup_for([])
        self.assertFalse(self.config.exists())
        self.assertEqual(settings.configuration(require_team=False), ("", "com.example.cabledrop"))

    def test_setup_file_error_language(self):
        for language, expected in [("en", "source folder is writable"), ("zh-Hans", "源码文件夹可写")]:
            with self.subTest(language=language), patch.object(settings, "LANGUAGE", language):
                error = PermissionError(13, "Permission denied", "Config/Local.xcconfig")
                with patch.object(settings, "setup", side_effect=error), self.assertRaises(SystemExit) as caught:
                    settings.main()
                message = str(caught.exception)
                self.assertIn(expected, message)
                self.assertIn("(13)\nConfig/Local.xcconfig", message)

    def test_install_selection(self):
        phones = {"first": "iPhone", "second": "iPhone"}
        with patch("builtins.input", return_value="2"), redirect_stdout(io.StringIO()):
            self.assertEqual(install.select_phone(phones, "first"), "second")
        with patch("builtins.input", return_value=""), redirect_stdout(io.StringIO()):
            self.assertEqual(install.select_phone(phones, "second"), "second")
        with self.assertRaises(settings.Problem):
            install.select_phone(phones, requested="missing")
        self.assertEqual(install.select_phone(phones, requested="FIRST"), "first")

    def test_filter(self):
        def row(udid, kind, transport):
            return {"hardwareProperties": {"udid": udid, "deviceType": kind},
                    "connectionProperties": {"transportType": transport}}
        rows = [row("one", "iPhone", "wired"), row("two", "iPad", "wired"), row("three", "iPhone", "localNetwork")]
        self.assertEqual(install.wired_phones(rows), {"one": "iPhone"})
        with patch.object(install, "connected", side_effect=[{}, {"one": "iPhone"}]), \
             patch.object(install, "verify_ready"), patch.object(install.time, "sleep"), redirect_stderr(io.StringIO()):
            self.assertEqual(install.ready_phone(wait=True), "one")

    def test_build_only(self):
        self.setup_for([self.left])
        with patch.object(install, "build_signed", return_value=Path(self.temp.name)) as build, \
             patch.object(install, "check_profile") as profile, \
             patch.object(install, "device_json", side_effect=AssertionError("Unexpected device access")), \
             patch.object(install, "run", side_effect=AssertionError("Unexpected installation")), redirect_stdout(io.StringIO()):
            install.main(["--build-only"])
        self.assertIsNone(build.call_args.args[1])
        self.assertEqual(profile.call_args.args[2], settings.team_prefix(self.left) + ".ios")

    def test_renewal_identity(self):
        self.setup_for([self.left])
        with patch.object(install, "connected", side_effect=AssertionError("Unexpected device access")), self.assertRaises(settings.Problem):
            install.main(["--renew", "first", "org.example.different.ios"])

    def test_install_record(self):
        import datetime
        self.setup_for([self.left])
        expiry = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=7)
        local = Path(self.temp.name) / ".local"
        with patch.object(install, "LOCAL", local), patch.object(install, "connected", return_value={"first": "iPhone"}), \
             patch.object(install, "verify_ready"), patch.object(install, "build_signed"), \
             patch.object(install, "check_profile", return_value=expiry), \
             patch.object(install, "run", return_value=type("Result", (), {"returncode": 0})()) as run, \
             patch.dict("os.environ", {"CABLEDROP_DEVICE": "first"}), redirect_stdout(io.StringIO()):
            install.main([])
        self.assertIn("first", run.call_args.args[0])
        self.assertEqual((local / "device").read_text().strip(), "first")


if __name__ == "__main__":
    unittest.main()
