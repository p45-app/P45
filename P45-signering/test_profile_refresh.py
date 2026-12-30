"""Run with python3 -m unittest discover -s P45-signering."""
import plistlib
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import p45_signering as helper


class ProfileRefreshTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.caches = [root / "current", root / "legacy"]
        for directory in self.caches:
            directory.mkdir()
        for item in (patch.object(helper, "BASE", root),
                     patch.object(helper, "STATE", root / "state"),
                     patch.object(helper, "RESULT", root / "result"),
                     patch.object(helper, "POLICY", root / "policy"),
                     patch.object(helper, "LOG", root / "test.log"),
                     patch.object(helper, "profile_caches", return_value=self.caches),
                     patch.object(helper, "run", side_effect=lambda args, **kw: Path(args[-1]).read_bytes())):
            item.start()
            self.addCleanup(item.stop)
        self.config = dict(project=str(root), device="phone")
        self.state = dict(bundle="test.p45", device="phone")
        (root / "project.pbxproj").write_text('DEVELOPMENT_TEAM = "ABC1234567";')
        self.app = self.profile("app")
        self.widget = self.profile("widget", bundle="test.p45.widgets", directory=1)

    def profile(self, name, bundle="test.p45", team="ABC1234567", device="phone", dev=True, directory=0):
        path = self.caches[directory] / (name + ".mobileprovision")
        path.write_bytes(plistlib.dumps(dict(TeamIdentifier=[team], ProvisionedDevices=[device],
            Entitlements={"get-task-allow": dev, "application-identifier": team + "." + bundle})))
        return path

    def test_failure_restores_both_and_never_moves_unrelated_profiles(self):
        keep = [self.profile("other", "other.app"), self.profile("wildcard", "*"),
                self.profile("distribution", dev=False), self.profile("device", device="other"),
                self.profile("team", team="OTHER12345")]
        with self.assertRaisesRegex(RuntimeError, "build failed"):
            with helper.fresh_profiles(self.config, self.state):
                self.assertTrue(all(p.exists() for p in keep))
                self.assertFalse(self.app.exists())
                self.assertFalse(self.widget.exists())
                raise RuntimeError("build failed")
        self.assertTrue(self.app.exists() and self.widget.exists())

    def test_new_profile_wins_on_filename_collision(self):
        with helper.fresh_profiles(self.config, self.state):
            self.app.write_bytes(b"replacement")
        self.assertEqual(self.app.read_bytes(), b"replacement")
        self.assertTrue(self.widget.exists())

    def test_unknown_team_does_not_touch_cache(self):
        (Path(self.config["project"]) / "project.pbxproj").write_text("")
        with helper.fresh_profiles(self.config, self.state):
            self.assertTrue(self.app.exists() and self.widget.exists())

    def test_recover_after_interruption(self):
        saved = helper.BASE / "profile-backup" / "0"
        saved.mkdir(parents=True)
        self.app.rename(saved / self.app.name)
        helper.restore_profiles()
        self.assertTrue(self.app.exists())

    def test_automatic_checks_respect_disabled_and_early_settings(self):
        helper.save(helper.STATE, dict(self.state, expires=time.time() + 2 * helper.DAY))
        for days in (0, 1):
            helper.save(helper.POLICY, {"days": days})
            helper.install(self.config, automatic=True)
        helper.run.assert_not_called()
        self.assertFalse(helper.RESULT.exists())

    def test_due_automatic_build_refreshes_both_and_only_installs_extension_of_expiry(self):
        now = time.time()
        old = dict(self.state, expires=now + 2 * helper.DAY)
        helper.save(helper.STATE, old)
        builds, installs = [], []

        def run(args, **kwargs):
            if args[0] == "/usr/bin/security":
                return Path(args[-1]).read_bytes()
            if args[0] == helper.XCODE:
                self.assertFalse(self.app.exists() or self.widget.exists())
                self.assertIn("-allowProvisioningUpdates", args)
                root = Path(args[args.index("-derivedDataPath") + 1]).parent
                self.assertNotEqual(root, helper.BASE)
                builds.append(root)
                app = root / "produkter/OpenBlue.app"
                (app / "PlugIns/P45Widgets.appex").mkdir(parents=True)
                (app / "Info.plist").write_bytes(plistlib.dumps(
                    dict(P45PairingKey="fixture", CFBundleIdentifier=self.state["bundle"])))
            if args[0] == helper.XCRUN:
                installs.append(args)
        helper.run.side_effect = run
        new = now + 7 * helper.DAY
        with patch.object(helper, "pairing_key", return_value="fixture"), patch.object(
                helper, "profile_expiry", side_effect=[new, old["expires"], new, new]):
            helper.install(self.config, automatic=True)
            self.assertFalse(installs)
            self.assertEqual(helper.load(helper.STATE), old)
            helper.install(self.config, automatic=True)
        self.assertEqual(len(set(builds)), 2)
        self.assertFalse(any(root.exists() for root in builds))
        self.assertTrue(self.app.exists() and self.widget.exists())
        self.assertEqual(len(installs), 1)
        result = helper.load(helper.STATE)
        self.assertEqual(result["expires"], new)
        self.assertEqual(result["last_automatic"], result["installed"])
