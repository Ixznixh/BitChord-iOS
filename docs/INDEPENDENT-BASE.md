# Independent release base

The `independent-base` branch starts at validated Build 21 (`84c1744`, Tests #89). Build 22 changes the distribution channel, not the player or its stored data. Future feature branches should start here; upstream changes are reviewed and integrated manually only if requested. The existing upstream branches, GPL/AGPL license and contributor credits remain intact.

## Versioning and publishing

- Keep the existing app/extension bundle identifiers and app group for in-place sideloaded updates. Increment the build number for each new IPA.
- The Tests workflow builds and tests changes on this branch and only packages an IPA after the full gate succeeds. Test the candidate on a physical iPhone before publishing it.
- After physical device approval, publish through the [sideloader publication process](SIDELOADER-SOURCE.md). It creates a release in **Ixznixh/BitChord-iOS**, verifies the IPA, and synchronizes both `source.json` and `updates/channel.json`. The latter remains the in-app manifest.
- Both feeds are empty until a release is published. The app's download button opens this fork's Releases page. Do not point the app at upstream releases or claim a candidate is stable.
- Remote crash reporting stays disabled until an independent crash inbox is configured. Local diagnostic logs remain available. External music and integration services remain unchanged.
