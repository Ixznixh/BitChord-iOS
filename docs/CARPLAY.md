# Apple CarPlay (optional signed build)

BitChord already contains a native CarPlay audio scene and coordinator, with browsing, Now Playing, playback, queue, and library integration. The normal unsigned IPA distributed through the bubu source deliberately does **not** request the restricted CarPlay audio entitlement: adding it would not grant permission and could prevent installation through ordinary sideloaders.

## Requirements

- An Apple developer team with the CarPlay audio capability approved by Apple for the app's App ID.
- An Apple-issued provisioning profile for that App ID that permits `com.apple.developer.carplay-audio` and the app's application group. The widget and share extension need their own compatible profiles and existing app group access.
- Xcode and a device/car (or Xcode's CarPlay simulator for UI tests).

Request the capability at [Apple CarPlay developer resources](https://developer.apple.com/carplay/). See [CarPlay audio entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.carplay-audio).

## Build using approved signing

1. Open `BitChord.xcworkspace` in Xcode. Select the **BitChord app target**, not the widget or share extension.
2. Configure the Apple-approved team, App ID and provisioning profile. If your team uses another permitted bundle ID or app group, align the app and both extensions' identifiers, entitlements and shared app-group references consistently. Do not change the public sideloader bundle ID.
3. For the app target only, in Build Settings, set **Code Signing Entitlements** to `Config/BitChordCarPlay.entitlements` for the configuration used by your private signed build. This opt-in file retains the existing application-group entitlement and requests CarPlay audio. Keep `Config/BitChord.entitlements` as the standard repository setting. Keep the widget and share extension entitlement settings unchanged.
4. Build and sign with the approved profiles. Inspect the signed app's entitlements using `codesign -d --entitlements :- /path/to/BitChord.app` on macOS. Check that the actual embedded provisioning profile authorizes the same capability (for example, inspect it using `security cms -D -i /path/to/BitChord.app/embedded.mobileprovision`).
5. Install the signed build and verify it appears in Settings > General > CarPlay > your car > Customize. Connect while parked and test playback, Now Playing, next/previous, queue browsing, library, downloads, disconnect and reconnect. Simulator rendering is not proof of real-car availability.

Do not distribute this opt-in build through the standard unsigned IPA source. The public workflow and regular sideload release stay unchanged. A free sideloaded build may still send audio and standard media controls to a car through the system, but that is not a guarantee of a native CarPlay app tile.

## Regression coverage

Existing `App/BitChordTests/System/CarIntegrationTests.swift` exercises folder navigation, search data, account changes, queue windows, player controls and autoplay. Run the existing test plan and validate the signed app on a car before claiming native CarPlay support. Apple entitlement approval, signing and device verification are external prerequisites, not completed by this repository configuration.
