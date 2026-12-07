# Read-only storage installer media

VirtHelm 0.1.148 adds **Storage → Overview → Installer media** for a
current active storage that advertises ISO images or container templates.
Choose **ISO images** or **Container templates** to list the files visible
through that node. Opening the page does not start a request. This is not
a download, upload or mount tool.

The gateway only uses `GET /nodes/{node}/storage/{storage}/content` with
one explicit content filter: `iso` or `vztmpl`. The
[pve-storage 8.3.9](https://github.com/proxmox/pve-storage/blob/9aab8f6f52b314fda5e2aceef6472ffd21b7d5b3/src/PVE/API2/Storage/Content.pm#L19-L170)
and [pve-storage 9.1.26](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Storage/Content.pm#L22-L190)
handlers require `Datastore.Audit` or `Datastore.AllocateSpace` on
`/storage/{storage}` and also apply per-volume access checks. The app never
requests broader privileges or falls back to an unfiltered listing.

The projection checks the exact storage ID, requested volume kind and a
bounded single-component filename before retaining a name and optional
reported byte size. Up to 256 checked entries are displayed, after a
[bounded scan](276-fix-storage-content-identity-limit.md) checks for conflicts
beyond that display limit. Conflicting, duplicate or invalid identities are
omitted and the result is labeled partial.
Empty means no media of the selected type was returned, not proof that
none exists. Missing exact size is not replaced by a reported estimate.
No disk image, backup or snippet metadata is shown.

The view requires a fresh, complete observation of the exact node/storage
pair. Replaced or stale inventory, backgrounding, auth or network loss
drops results. A delayed result from one media kind cannot replace another
kind's list. Requests are foreground-only, with at most one outstanding
read of each kind in the view. Nothing is persisted, transferred or changed.

Synthetic checks cover the request path and filters, ACL denial, same-name
storage separation, bounds and 320 dp / 200% text redaction. Live 8.4/9.2
restricted-ACL and storage backend fixtures and physical Android/TalkBack
testing remain open.
