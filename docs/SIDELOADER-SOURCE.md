# BitChord by bubu — sideloader source

Add this URL in AltStore Classic or SideStore:

```
https://raw.githubusercontent.com/Ixznixh/BitChord-iOS/independent-base/source.json
```

The source is free, shows developer name **bubu**, preserves the BitChord app name and bundle identifier, and hosts IPA downloads on the fork's public GitHub Releases. It is intentionally empty until a validated IPA is published. It does not install through AltStore PAL, which uses a different distribution and notarization flow.

## Publish a release after device validation

1. Wait for a full Tests workflow on `independent-base` to finish successfully, including verified IPA packaging. Download and test that exact IPA on an iPhone.
2. With the owner's approval, add/update `distribution/publish.json` on `independent-base` with the numeric GitHub Actions run ID, `"deviceTested": true`, and a nonempty `"notes"` string. This request triggers the Publish BitChord sideloader release workflow. Do not include a fabricated run ID or use `[skip ci]` for the request.
3. The publisher checks the successful run and the verified IPA job, downloads the matching artifact, validates the code signature, reads app and extension permissions and the version from the IPA, publishes it under the correct Git tag, then downloads the release asset and compares bytes. Only then does it update both feeds.
4. Refresh the source in the sideloader and check the listing and update installation. Keep the same signing identity and bundle identifiers; remove the original developer's source rather than uninstalling your app.

The release job runs only on an explicit request committed to the fork's own branch. It will not publish from a pull request, an unsuccessful run, or an older version. Other project contributors retain their credits in the repository.

If the release is created but the subsequent feed push fails (for example, a concurrent change), rerun the publication job against the latest branch. It checks the already existing release asset before attempting to update the feeds.
