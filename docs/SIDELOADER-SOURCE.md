# BitChord by bubu — sideloader source

Add this URL in AltStore Classic or SideStore:

```
https://raw.githubusercontent.com/Ixznixh/BitChord-iOS/independent-base/source.json
```

The source is free, shows developer name **bubu**, preserves the BitChord app name and bundle identifier, and hosts IPA downloads on the fork's public GitHub Releases. It is intentionally empty until a validated IPA is published. It does not install through AltStore PAL, which uses a different distribution and notarization flow.

## Publish a testing release before device validation

Only with the owner's explicit approval, a CI-verified candidate may be made available in this same source by setting `"channel": "candidate"` and `"deviceTested": false` in the publication request, together with the run ID and release notes. This is a public GitHub prerelease; both source manifests explicitly identify it as testing and not yet physically validated. It must pass the same CI, IPA validation and asset comparison as a stable release. Never mark a device test as passed until it was actually performed.

To promote the same artifact after physical testing, set `"channel": "stable"` and `"deviceTested": true` with the same run ID and final notes. The release asset must be identical before promotion. If a candidate needs to be withdrawn, remove that build's entries from both source manifests in one commit (restore the previous approved manifests, if any). This removes its listing/update offer after refresh; installed copies are not automatically uninstalled.

## Publish a release after device validation

1. Wait for a full Tests workflow on `independent-base` to finish successfully, including verified IPA packaging. Download and test that exact IPA on an iPhone.
2. With the owner's approval, add/update `distribution/publish.json` on `independent-base` with the numeric GitHub Actions run ID, `"deviceTested": true`, and a nonempty `"notes"` string. This request triggers the Publish BitChord sideloader release workflow. Do not include a fabricated run ID or use `[skip ci]` for the request.
3. The publisher checks the successful run and the verified IPA job, downloads the matching artifact, validates the code signature, reads app and extension permissions and the version from the IPA, publishes it under the correct Git tag, then downloads the release asset and compares bytes. Only then does it update both feeds.
4. Refresh the source in the sideloader and check the listing and update installation. Keep the same signing identity and bundle identifiers; remove the original developer's source rather than uninstalling your app.

The release job runs only on an explicit request committed to the fork's own branch. It will not publish an unsuccessful run or an older version. Other project contributors retain their credits in the repository.

If the release is created but the subsequent feed push fails (for example, a concurrent change), rerun the publication job against the latest branch. It checks the already existing release asset before attempting to update the feeds.

## In-app update notice

Install the first independent build (Build 22 or later) once. Earlier builds may still check the original developer's release source; adding our sideloader source does not change the updater embedded in those old IPAs.

With the independent build installed, every new approved release published by the workflow is announced in the app. At launch, BitChord checks our `updates/channel.json` after a short delay, compares both marketing version and build number, and presents the existing Software Update sheet when a newer release is available. What's New displays the published release notes. From Build 24 onward Download Now hands the exact published IPA to SideStore first (then AltStore Classic or its legacy scheme), falling back to this fork's GitHub Releases if no sideloader can open it. Builds 22 and 23 open GitHub Releases. Remind Me Later dismisses the sheet until a future launch. The Home update arrow reopens it. This is a launch-time check, not an APNs notification, and commits without successful full CI and verified IPA packaging are never advertised as releases. Device testing is required for a stable release.

Write the release notes with a short introductory paragraph and optional Markdown headings and bullets. The same notes appear in the sideloader's What's New and the in-app notice. Example structure (replace the bullets with verified changes for each release):

```markdown
A new BitChord by bubu update is available.

## What's new

- Independent release channel and update notices.
- Apple CarPlay signing preparation (requires Apple approval; not active in ordinary sideloaded IPAs).
```

The publisher runs an offline regression test for synchronized feeds, newer build selection, idempotent re-publication and rollback prevention before publishing the verified IPA. The fixture uses mock permissions and never uploads a test build.

## Manual asset upload fallback

If GitHub Actions is denied release creation even with `contents: write`, the owner can create the GitHub prerelease in the web UI and upload the exact IPA extracted from the successful CI artifact. Use the version/build tag, target a branch fixed to the CI head SHA, and select prerelease for a testing candidate. Do not upload a rebuilt or re-signed IPA. A fresh publication request (same run ID, same channel and notes) verifies the tag's commit and downloads and compares the manually uploaded asset before updating the manifests. The verified manifest artifact is retained in case the runner cannot push the source update.
