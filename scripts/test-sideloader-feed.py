#!/usr/bin/env python3
"""Offline regression checks for synchronized store and in-app release feeds."""
import contextlib
import hashlib
import importlib.util
import io
import json
import pathlib
import plistlib
import shutil
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = pathlib.Path(__file__).resolve().parent
ROOT = SCRIPTS.parent
spec = importlib.util.spec_from_file_location("prepare_sideloader_feed", SCRIPTS / "prepare-sideloader-feed.py")
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)


class UpdatePublicationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = pathlib.Path(self.tmp.name)
        (self.root / "updates").mkdir()
        store = json.loads((ROOT / "source.json").read_text(encoding="utf-8"))
        store["apps"] = []
        store["featuredApps"] = []
        channel = json.loads((ROOT / "updates/channel.json").read_text(encoding="utf-8"))
        channel["apps"][0]["versions"] = []
        publisher.write_json(self.root / "source.json", store)
        publisher.write_json(self.root / "updates/channel.json", channel)
        self.app = self.root / "BitChord.app"
        self.app.mkdir()
        self.output = self.root / "prepared"

    def prepare(self, version, build, notes):
        (self.app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": publisher.BUNDLE,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build,
            "MinimumOSVersion": "17.0",
        }))
        ipa = self.root / f"BitChord-{version}-{build}.ipa"
        # Not a real IPA: the publication workflow verifies the actual signed archive separately.
        ipa.write_bytes(b"test fixture")
        with patch.object(publisher, "permissions", return_value={"entitlements": [], "privacy": {}}), \
                contextlib.redirect_stdout(io.StringIO()):
            publisher.prepare(self.root, self.output, ipa, self.app, notes)
        store = json.loads((self.output / "source.json").read_text(encoding="utf-8"))
        channel = json.loads((self.output / "channel.json").read_text(encoding="utf-8"))
        shutil.copyfile(self.output / "source.json", self.root / "source.json")
        shutil.copyfile(self.output / "channel.json", self.root / "updates/channel.json")
        return store, channel

    def test_publish_updates_both_feeds_with_identical_release_notes(self):
        notes = "A new BitChord by bubu update is available.\n\n## What's new\n- Playback fixes"
        store, channel = self.prepare("1.0.4", "22", notes)
        app, update = store["apps"][0], channel["apps"][0]["versions"][0]
        self.assertEqual(app["developerName"], "bubu")
        self.assertEqual(app["bundleIdentifier"], publisher.BUNDLE)
        self.assertEqual(store["featuredApps"], [publisher.BUNDLE])
        self.assertEqual(update, {"version": "1.0.4", "buildVersion": "22", "localizedDescription": notes})
        self.assertEqual(app["versions"][0]["localizedDescription"], notes)
        self.assertEqual(app["versions"][0]["sha256"], hashlib.sha256(b"test fixture").hexdigest())
        self.assertEqual(app["versions"][0]["downloadURL"],
                         "https://github.com/Ixznixh/BitChord-iOS/releases/download/v1.0.4-build22/BitChord-1.0.4-22.ipa")

    def test_next_build_is_first_and_republishing_does_not_duplicate_it(self):
        self.prepare("1.0.4", "22", "First build")
        _, channel = self.prepare("1.0.4", "23", "Next build")
        self.assertEqual([r["buildVersion"] for r in channel["apps"][0]["versions"]], ["23", "22"])
        store, channel = self.prepare("1.0.4", "23", "Next build")
        self.assertEqual([r["buildVersion"] for r in store["apps"][0]["versions"]], ["23", "22"])
        self.assertEqual([r["buildVersion"] for r in channel["apps"][0]["versions"]], ["23", "22"])

    def test_older_build_cannot_replace_the_published_update(self):
        self.prepare("1.0.4", "23", "Newer build")
        with self.assertRaisesRegex(ValueError, "older build"):
            self.prepare("1.0.4", "22", "Older build")
        channel = json.loads((self.root / "updates/channel.json").read_text())
        self.assertEqual(channel["apps"][0]["versions"][0]["buildVersion"], "23")


if __name__ == "__main__":
    unittest.main()
