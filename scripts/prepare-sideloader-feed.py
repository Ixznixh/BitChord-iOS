#!/usr/bin/env python3
"""Prepare source manifests from a verified, extracted IPA, before publishing it."""
import argparse
import datetime as dt
import hashlib
import json
import pathlib
import plistlib
import re
import subprocess

REPO = "Ixznixh/BitChord-iOS"
BUNDLE = "com.music.bitchord"
ICON = f"https://raw.githubusercontent.com/{REPO}/independent-base/.github/assets/icon.png"


def version_key(version, build):
    def numbers(value):
        if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", value):
            raise ValueError(f"Invalid version/build: {value}")
        parts = [int(n) for n in value.split(".")]
        while len(parts) > 1 and parts[-1] == 0:
            parts.pop()
        return tuple(parts)
    return numbers(version), numbers(build)


def info(bundle):
    return plistlib.loads((bundle / "Info.plist").read_bytes())


def permissions(app):
    entitlements = set()
    privacy = {}
    for bundle in [app, *sorted((app / "PlugIns").glob("*.appex"))]:
        result = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(bundle)],
                                capture_output=True, check=True)
        if result.stdout:
            entitlements.update(plistlib.loads(result.stdout))
        for key, value in info(bundle).items():
            if key.endswith("UsageDescription") and isinstance(value, str):
                privacy.setdefault(key, value)
    return {"entitlements": sorted(entitlements - {
        "application-identifier", "com.apple.developer.team-identifier"
    }), "privacy": privacy}


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def prepare(root, output, ipa, app, notes):
    app_info = info(app)
    version, build = app_info["CFBundleShortVersionString"], app_info["CFBundleVersion"]
    if app_info["CFBundleIdentifier"] != BUNDLE:
        raise ValueError("Unexpected app bundle identifier")
    current_key = version_key(version, build)
    tag = f"v{version}-build{build}"
    if ipa.name != f"BitChord-{version}-{build}.ipa":
        raise ValueError("IPA filename does not match Info.plist")
    if ipa.stat().st_size <= 0:
        raise ValueError("Empty IPA")
    feed = json.loads((root / "source.json").read_text(encoding="utf-8"))
    channel = json.loads((root / "updates/channel.json").read_text(encoding="utf-8"))
    apps = feed["apps"]
    if len(apps) > 1 or (apps and apps[0]["bundleIdentifier"] != BUNDLE):
        raise ValueError("Unexpected store app")
    if len(channel["apps"]) != 1 or channel["apps"][0]["bundleIdentifier"] != BUNDLE:
        raise ValueError("Unexpected in-app channel")
    previous = apps[0]["versions"] if apps else []
    for releases in [previous, channel["apps"][0]["versions"]]:
        if releases and current_key < version_key(releases[0]["version"], releases[0]["buildVersion"]):
            raise ValueError("Refusing to publish an older build")
    download = f"https://github.com/{REPO}/releases/download/{tag}/{ipa.name}"
    date = dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")
    digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
    entry = {"version": version, "buildVersion": build, "date": date,
             "sha256": digest,
             "localizedDescription": notes, "downloadURL": download, "size": ipa.stat().st_size,
             "minOSVersion": app_info["MinimumOSVersion"]}
    if previous and current_key == version_key(previous[0]["version"], previous[0]["buildVersion"]):
        if (previous[0]["downloadURL"] != download or previous[0]["size"] != entry["size"]
                or previous[0].get("sha256", digest) != digest):
            raise ValueError("Existing release version conflicts with this IPA")
        entry["date"] = previous[0]["date"]
    history = [entry, *[r for r in previous if version_key(r["version"], r["buildVersion"]) != current_key]]
    feed["apps"] = [{
        "name": "BitChord", "bundleIdentifier": BUNDLE, "developerName": "bubu",
        "subtitle": feed["subtitle"],
        "localizedDescription": feed["description"],
        "iconURL": ICON, "tintColor": "#E5404F", "category": "entertainment",
        "versions": history, "appPermissions": permissions(app),
        "version": version, "versionDate": entry["date"], "versionDescription": notes,
        "downloadURL": download, "size": entry["size"]
    }]
    feed["featuredApps"] = [BUNDLE]
    # Keep the existing in-app updater synchronized with the store.
    channel["apps"][0]["versions"] = [
        {k: r[k] for k in ("version", "buildVersion", "localizedDescription")} for r in history
    ]
    output.mkdir(parents=True, exist_ok=True)
    write_json(output / "source.json", feed)
    write_json(output / "channel.json", channel)
    print(json.dumps({"version": version, "build": build, "tag": tag,
                      "downloadURL": download, "size": entry["size"]}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=pathlib.Path, required=True)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    parser.add_argument("--ipa", type=pathlib.Path, required=True)
    parser.add_argument("--app", type=pathlib.Path, required=True)
    parser.add_argument("--notes", type=pathlib.Path, required=True)
    args = parser.parse_args()
    notes = args.notes.read_text(encoding="utf-8").strip()
    if not notes:
        raise ValueError("Release notes required")
    prepare(args.root, args.output, args.ipa, args.app, notes)


if __name__ == "__main__":
    main()
