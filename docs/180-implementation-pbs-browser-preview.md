# Read-only Proxmox Backup Server browser

VirtHelm 0.1.137 adds **Browse Backup Server** on onboarding and in
**Settings → Connections**. It does not require a PVE connection. Connect
to a PBS 4.2 HTTPS origin (port 8007 by default), then browse visible
datastores, namespaces, backup groups and snapshot timestamps. It shows
reported snapshot protection when available. Snapshot presence or
protection does not prove integrity or recoverability.

## Session and trust

- Enter a separate PBS API token. The first version check sends no token.
  After the expected 4.2 version is returned, only the configured HTTPS
  origin receives the PBS token. The gateway does not use PVE profiles,
  credentials, cookies, certificate exceptions, or routes.
- Use a certificate trusted by the device and matching the hostname.
  Redirects are rejected. This preview does not support a fingerprint or
  insecure certificate override. It does not request wider permissions;
  use a PBS token scoped to the backup metadata you intend to browse. PBS
  intersects the token’s ACL with its owner’s ACL. For live acceptance,
  compare a token scoped to one child namespace against the official client
  with the same group ID in root and the child; do not widen access just
  because root is denied.
- This is a foreground, session-only connection. Credentials and backup
  metadata are not saved. Backgrounding, covering or closing the screen
  discards its data, closes the client and prevents late responses from
  reopening it. The disconnected form can keep an explicitly saved
  [local address preset](pbs-endpoint-presets.md), not a saved PBS session
  or token. A persistent, separately secured PBS profile is deferred.
- The snapshot browsing path uses only five GET endpoints: version,
  datastore list, namespace list, groups and snapshots filtered by exact
  namespace and group. It does not fetch backup contents, edit, run
  verification or pruning, or restore.

[Back or Up cancels a pending child read](205-fix-pbs-pending-navigation.md)
and reloads the immediate parent without reconnecting.

## Coverage and limits

Server ACLs determine what is visible. VirtHelm distinguishes an empty
response from missing permissions or unreadable data, and does not invent
a root namespace for a token limited to a child namespace, or substitute a
root group with the same ID. An explicitly mismatched namespace in returned
group or snapshot metadata is ignored. Responses are
capped at 1 MiB and the preview displays at most 250 rows per response.
[Bounded identity checks](281-fix-pbs-preview-conflicts.md) include later rows
before reporting counts or snapshot metadata.
Within one loaded backup group, [compare two recovery points](pbs-snapshot-comparison.md)
by their reported dates, protection, verification and optional sizes
without reading PBS again. The comparison cannot select a disputed
timestamp or establish which archive is restorable.
**Show more** pages through the bounded local result; it does not imply
the server exposes a pagination cursor or a complete audit inventory.

Source references: [PBS 4.2 token/ACL documentation](https://pbs.proxmox.com/docs/user-management.html),
[official API viewer](https://pbs.proxmox.com/docs/api-viewer/index.html),
and the [upstream datastore](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/datastore.rs)
and [namespace](https://github.com/proxmox/proxmox-backup/blob/4940514b0f05d6cd6a5f711edfdd47c1fa41b537/src/api2/admin/namespace.rs)
reference implementation. The source mirror is a historical reference,
not exact 4.2 runtime validation. Synthetic tests exercise unauthenticated
version discovery, origin/redirect bounds, scoped query fields, partial
lists, narrow navigation, and cancellation on backgrounding.

If parsing withholds every row, the browser says **No usable … in this
response**, not **No … visible to this token**. An empty valid list has a
different meaning. The [PBS acceptance lane](278-release-acceptance-handoff.md#3a-confirm-the-read-only-backup-server-preview-separately)
records these states without treating synthetic checks as live evidence.

Live PBS 4.2 patch-level contracts, restricted and revoked tokens, trusted
CA scenarios, Android device privacy/accessibility and independent review
remain release gates. No real backup server or live credential was used.

Local verification: 682 Flutter tests with coverage, 24 Python tests,
Dart formatting/analysis, generated Android runner checks and an ARM64
Flutter bundle passed. The Gradle distribution download blocked native
APK build in the local environment; hosted Android CI remains the exact
native build gate.
