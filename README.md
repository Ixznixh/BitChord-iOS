<div align="center">

<br/>

<img src=".github/assets/icon.png" alt="BitChord by bubu app icon" width="148" />

# BitChord by bubu

### An independently maintained YouTube Music client for iPhone and iPad

<br/>

[![Version](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FIxznixh%2FBitChord-iOS%2Findependent-base%2Fsource.json&query=%24.apps%5B0%5D.versions%5B0%5D.version&label=version&style=for-the-badge&labelColor=0d1117&color=e5404f)](#install)
[![Build](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FIxznixh%2FBitChord-iOS%2Findependent-base%2Fsource.json&query=%24.apps%5B0%5D.versions%5B0%5D.buildVersion&label=build&style=for-the-badge&labelColor=0d1117&color=238636)](#install)
[![License](https://img.shields.io/github/license/Ixznixh/BitChord-iOS?style=for-the-badge&labelColor=0d1117)](LICENSE)
[![Platform](https://img.shields.io/badge/iOS-17%2B-0d1117?style=for-the-badge)](#requirements)

<br/>

[Install](#install) · [What's New](#whats-new-in-this-fork) · [Features](#features) · [Building from Source](#building-from-source) · [Credits](#credits) · [License](#license)

</div>

> [!IMPORTANT]
> BitChord is not affiliated with, endorsed by, or connected to YouTube, Google, or Apple in any way. Use it at your own discretion.

---

## About

**BitChord by bubu** is an independently maintained iOS fork on the `independent-base` branch, built on top of the open-source iOS port by [maanya145](https://github.com/maanya145/BitChord-iOS) and [BitChord for Android](https://github.com/kushagrasinghx/BitChord) by [Kushagra Singh](https://github.com/kushagrasinghx).

It ships with its own verified SideStore / AltStore source, its own in-app update channel, zero upstream crash telemetry, and ongoing playback, lyrics, audio-routing, and resilience improvements tested on device and gated by CI.

> [!NOTE]
> **Active branch:** All development and releases live on [`independent-base`](https://github.com/Ixznixh/BitChord-iOS/tree/independent-base).

---

## Install

### SideStore / AltStore (recommended)

Add the **BitChord by bubu** source URL:

```text
https://raw.githubusercontent.com/Ixznixh/BitChord-iOS/independent-base/source.json
```

### Direct IPA

Download the latest verified release IPA from [**Releases**](https://github.com/Ixznixh/BitChord-iOS/releases/latest) (currently **1.0.5, Build 44**).

- The in-app updater reads only [`updates/channel.json`](https://raw.githubusercontent.com/Ixznixh/BitChord-iOS/independent-base/updates/channel.json) — no upstream releases are offered.
- Keep the same signing identity and bundle identifiers for in-place updates so your library, cache, and settings carry over. Back up your data before upgrading.

### Requirements

- iPhone or iPad running **iOS 17 or later**
- **SideStore**, **AltStore**, or another signing tool (not on the App Store)

---

## What's New in This Fork

- **Reliable YouTube Playback & Fast Cold Starts:** Tokenless `sw.js_data` anonymous `visitorData` rotation on refused probes, `visionOSSafari` / `visionOS01` / `androidVRLegacy` fallback profiles, `50 ms` hedged requests, lazy cipher prewarm, delayed read-ahead prefetching so cold opens stay fast, parallel `AVAsset` metadata loading, and detailed HTTP probe failure logs.
- **Smooth Starts & Crossfade Safety:** `PreEffects` `MTAudioProcessingTap` ahead of `.spectral` time-pitch with `AVPlayer.preroll(atRate:)` to eliminate start-of-track stutter/rewinds, clean recovery when seeking during a synchronized `atHostTime` crossfade start, and generation-guarded route-change handling.
- **Poor-Network Resilience:** Lowered segmented stall floor (`32 KB` / `maxCuts = 3`), extended cache retry backoff, `4 s` post-stall `resumeBuffer`, route/session/epoch-scoped `offlineUntil` cooldowns, and monotonic cooldown budgeting for add-on sources.
- **Permanent Indic & Complex-Script Lyrics Fix:** Keeps shaped/complex-script rows intact during live word sweeps so matras, anusvara, and punctuation (e.g., Tamil, Hindi, Malayalam) never break or disappear.
- **Audio Transparency & Control:** `Spatial Audio` / `Multichannel` output captions, amber `Route Limit` warnings in Audio Pipeline with live Copy/Share diagnostics snapshots, per-headphone EQ auto-switch, custom 7-band presets, and portable EQ + Smart DJ JSON backup/restore.
- **Smart DJ, Queue & Library Polish:** Single-tap Smart DJ with mood chips and ducked voice commentary, AutoPlay 2.0, Spotify-style Home shelves, searchable `Playlists` / `Albums` / `Artists` views with list/grid toggle, swipe-to-Play-Next relocation, transition presets, sleep timer fade-out (`Off` / `15s` / `30s`), Wi-Fi-only smart caching, Replay listening streaks & language split, inline themed lyrics share cards, and Clear/Tinted widget cutouts with lock-free `WidgetPlaybackOwner`.
- **Automix v1.12 Foundation:** Ships the `MixPlanner` / `EnergyProfile` / `AutomixAnalysisStore` pipeline; `usesV112MixPlanner` stays `false` until Playback DSP echo-send and delayed incoming-start execution are wired.

---

## Features

### Playback & Audio
- Stream from YouTube Music with separate Wi-Fi and cellular quality settings, plus optional add-on sources for lossless and Dolby Atmos with automatic YouTube fallback.
- Crossfade (`0–12 s`), Automix, loudness normalization, skip silence, stereo widening, and a 7-band equalizer with calibrated per-headphone auto-switch and custom presets.
- Sleep timer (`15` / `30` / `45` / `60` min, custom, or end of track) with configurable fade-out (`Off` / `15s` / `30s`).
- On-device audio cache with size limits, optional Wi-Fi-only smart caching, and live Audio & Artwork cache usage.
- Live **Audio Pipeline** diagnostics sheet showing codec, bitrate, sample rate, bit depth, route limits, and Copy/Share export.

### Lyrics
- Line- and word-synced lyrics from lrc.red, LRCLIB, Genius, KuGou, BetterLyrics, BiniLyrics, LyricsPlus, Unison, and YouTube Music.
- Reorderable providers, global and per-song timing offsets, translation and romanization, intact complex-script rendering, per-track offline cache, and inline themed share cards (image and MP4).

### Library & Offline
- Multi-account Google sign-in with personal and brand profile switching.
- Searchable Spotify-style Library views (`Playlists`, `Albums`, `Artists`) with list/grid toggle.
- Connected Spotify library and playlist import, local playlists, Files app imports, offline downloads with embedded metadata & lyrics, and SMB / WebDAV network shares.
- JSON backup and restore for settings, history, custom EQ presets, headphone mappings, and Smart DJ preferences.

### Look, Feel & Integrations
- Dynamic artwork-driven colors, mesh gradients, animated cover art (Apple Music, Tidal, Spotify, community canvas), landscape & iPad layouts, seasonal Holiday Snow (date- and Reduce Motion-aware), 5 app icons, and 16 languages.
- **Listen Together** parties (code, link, or QR), **Replay** listening stats/streaks/language cards & posters, **Last.fm**, **ListenBrainz**, **Discord Rich Presence**, **Resonance**, and experimental **BitChord Connect**.

### iOS System
- Lock Screen and Control Center controls, Share extension, App Intents, and Home Screen / Lock Screen widgets (Light, Dark, Clear, and Tinted modes).
- **CarPlay:** UI code is present, but native CarPlay templates require Apple's CarPlay audio entitlement and are **not** available in the standard sideloaded IPA. See [`docs/CARPLAY.md`](https://github.com/Ixznixh/BitChord-iOS/blob/independent-base/docs/CARPLAY.md).

---

## Building from Source

### Requirements
- Mac with Xcode 26.6 (or newer compatible Xcode; CI runs on `macos-26-intel` with Xcode 26.6)
- An Apple ID for on-device signing (simulator requires no signing)

### Open in Xcode

```sh
git clone --branch independent-base https://github.com/Ixznixh/BitChord-iOS.git bitchord-ios
cd bitchord-ios
open BitChord.xcworkspace
```

Open **`BitChord.xcworkspace`** (not the `.xcodeproj`), choose the `BitChord` scheme, and update signing teams, bundle IDs (`com.music.bitchord`, `.widget`, `.share`), and the app group (`group.com.music.bitchord` in `App/Config/*.entitlements` and `App/Shared/SharedConstants.swift`) for your own device.

Optional Last.fm build settings (`LASTFM_API_KEY`, `LASTFM_API_SECRET`) can be passed to `xcodebuild` or configured on the `BitChord` target locally — never commit them.

### Scripts

```sh
scripts/kit-test.sh                      # BitChordKit tests on macOS (no simulator)
scripts/kit-test.sh --filter LyricsTests # Single module tests
scripts/kit-build-ios.sh                 # Build BitChordKit for iOS Simulator
scripts/app-build.sh                     # Build app, extensions, and test bundles
scripts/sim-test.sh                      # Run App/BitChord.xctestplan on simulator
scripts/make-ipa.sh                      # Build an unsigned Release IPA in build/
scripts/verify-ipa.sh build/<file>.ipa   # Verify signature and app-group entitlements
python3 scripts/test-sideloader-feed.py  # Validate source.json and channel.json sync
```

### CI & Release Flow

- **Tests (`.github/workflows/tests.yml`):** Compiles once in `Build for testing`, fans out 4 shards (`media`, `targeted`, `kit`, `app`) with `max-parallel: 2`, aggregates as `Build and test`, then builds and verifies the unsigned IPA.
- **Publish (`.github/workflows/publish-sideloader.yml`):** Triggered only by updating [`distribution/publish.json`](https://github.com/Ixznixh/BitChord-iOS/blob/independent-base/distribution/publish.json) on `independent-base`, gated on a green `Tests` run whose SHA is an ancestor of `HEAD`, and atomically publishes the GitHub Release, [`source.json`](https://github.com/Ixznixh/BitChord-iOS/blob/independent-base/source.json), and [`updates/channel.json`](https://github.com/Ixznixh/BitChord-iOS/blob/independent-base/updates/channel.json).

---

## Project Layout

```text
BitChord.xcworkspace      open this in Xcode
App/
  BitChord/               SwiftUI app (screens, services, CarPlay, App Intents)
  BitChordWidget/         Home Screen & Lock Screen widgets
  BitChordShare/          Share extension
  Shared/                 Shared constants and helpers
  BitChordTests/          App-hosted unit & view-model tests
  Config/                 Info.plists and entitlements
BitChordKit/              Swift package with all non-UI modules & tests
distribution/             Release gate manifest (publish.json)
updates/                  Independent in-app update feed (channel.json)
source.json               SideStore / AltStore source feed
scripts/                  Build, test, verification, and feed tooling
docs/                     Porting, CarPlay, and independent-base documentation
```

---

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) before opening a pull request. Target **`independent-base`** for PRs against this fork.

---

## Credits

- [**maanya145/BitChord-iOS**](https://github.com/maanya145/BitChord-iOS) — upstream iOS port.
- [**BitChord for Android**](https://github.com/kushagrasinghx/BitChord) by [Kushagra Singh](https://github.com/kushagrasinghx) and its [contributors](https://github.com/kushagrasinghx/BitChord/graphs/contributors) — original design, features, and behavior.
- [**binimum**](https://github.com/binimum/am-lyrics) — Apple-style lyrics animation, BiniLyrics, and LyricsPlus.
- Third-party dependencies & models (see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)): [AMSMB2](https://github.com/amosavian/AMSMB2) / libsmb2 (LGPL-2.1), [ONNX Runtime](https://onnxruntime.ai) (MIT), [Orchard](https://github.com/SFG5453/Orchard) (AGPL-3.0), Beat This!, Open-Unmix, and stream-resolution / integration references documented in `THIRD-PARTY-NOTICES.md`.

---

## Disclaimer and Legal Notice

BitChord by bubu is an independent third-party audio client. It is not affiliated with Google LLC, YouTube, YouTube Music, or Apple Inc.

- **No media hosting:** BitChord does not host, upload, or store copyrighted music. It plays local/network files you provide and streams from public or user-authenticated APIs.
- **User responsibility:** Ensure your use complies with local copyright laws and applicable service terms. Third-party services may change without notice.
- **Copyleft:** Free software under GPL-3.0 — any redistribution must include the corresponding source under the same license.

## License

Licensed under the [GNU General Public License v3.0](LICENSE). Files ported from Orchard remain under the [GNU Affero General Public License v3.0](LICENSES/AGPL-3.0.txt). See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for full notices.
