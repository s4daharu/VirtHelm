# Transfer guest filter presets and assemble partial release component evidence

- **Guests → Saved guest views → Transfer a filter preset** previews and
  copies one eligible filter's status, guest type and sort. Views restricted by
  connection-specific criteria cannot transfer; options are not silently
  dropped. A manually pasted preset requires a unique local name and explicit
  confirmation to add a saved view. It never replaces or activates a view. See
  [guest filter transfer](28-multisite-pdm-integration.md#implemented-transfer-one-guest-filter-between-local-saved-view-lists).
- The [offline release component evidence CLI](partial-release-component-evidence.md)
  separates executable files and recognized version markers observed in one APK
  from Dart dependencies resolved in its source. It uses independently pinned
  inputs; it is not a complete SBOM, a provenance proof, or a release gate.

The transfer makes no server or credential requests, and the CLI does not sign,
publish, or change the release workflow. Physical-device and live-server
acceptance are not implied.
