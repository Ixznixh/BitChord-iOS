#!/usr/bin/env python3
"""Ensure the standard sideload build never requests the restricted CarPlay entitlement."""
import pathlib
import plistlib

root = pathlib.Path(__file__).resolve().parent.parent
config = root / "App/Config"
key = "com.apple.developer.carplay-audio"
normal = plistlib.loads((config / "BitChord.entitlements").read_bytes())
optional = plistlib.loads((config / "BitChordCarPlay.entitlements").read_bytes())
if key in normal or optional != {**normal, key: True}:
    raise SystemExit("CarPlay entitlement must be opt-in and preserve standard entitlements")
for name in ("BitChordWidget.entitlements", "BitChordShare.entitlements"):
    if key in plistlib.loads((config / name).read_bytes()):
        raise SystemExit(f"Unexpected CarPlay entitlement in {name}")
project = (root / "App/BitChord.xcodeproj/project.pbxproj").read_text()
if project.count("CODE_SIGN_ENTITLEMENTS = Config/BitChord.entitlements;") != 2:
    raise SystemExit("The app's default Debug and Release entitlements must remain unchanged")
if "CODE_SIGN_ENTITLEMENTS = Config/BitChordCarPlay.entitlements;" in project:
    raise SystemExit("CarPlay entitlements must not be selected by default")
packager = (root / "scripts/make-ipa.sh").read_text()
if "--entitlements App/Config/BitChord.entitlements" not in packager or "BitChordCarPlay.entitlements" in packager:
    raise SystemExit("The public IPA packager must use standard entitlements")
print("CarPlay opt-in configuration and normal sideload signing verified")
