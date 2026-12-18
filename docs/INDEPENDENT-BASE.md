# Independent release base

The `independent-base` branch starts at validated Build 21 (`84c1744`, Tests #89). Build 22 changes the distribution channel, not the player or its stored data. Future feature branches should start here; upstream changes are reviewed and integrated manually only if requested. The existing upstream branches, GPL/AGPL license and contributor credits remain intact.

## Versioning and publishing

- Keep the existing app/extension bundle identifiers and app group for in-place sideloaded updates. Increment the build number for each new IPA.
- The Tests workflow builds and tests changes on this branch and only packages an IPA after the full gate succeeds. Test the candidate on a physical iPhone before publishing it.
- Publish the validated IPA as a release in **Ixznixh/BitChord-iOS**. Do not point the app at upstream releases or claim a candidate is stable.
- After publication, add the release as the first entry in `updates/channel.json` under the app's `versions`: `version`, `buildVersion` (both strings), and `localizedDescription` with the release notes. An empty list intentionally offers no update. The download button opens this fork's Releases page.
- This file is the in-app update manifest, not an AltStore/SideStore source. A store-specific feed can be added once there is a hosted release IPA.
- Remote crash reporting stays disabled until an independent crash inbox is configured. Local diagnostic logs remain available. External music and integration services remain unchanged.
