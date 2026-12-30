"""Run with python3 -m unittest discover -s P45-signering."""
import plistlib
import tempfile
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
