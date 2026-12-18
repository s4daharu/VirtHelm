# Review reported PBS encryption

Open **Browse Backup Server → Datastore → Namespace → Backup group →
Snapshots → Review reported encryption**. The review uses only the
already-loaded snapshots in that exact scope. It displays separate counts
for snapshots with an entry explicitly reported encrypted and snapshots
with uncertain entry evidence. A snapshot can be in both. The filters
compose with the existing date and verification filters and make no new
request. The summary counts the loaded list, not only the visible page or
current filters.

VirtHelm counts supported modes from unique reported index and blob entries.
An explicit recognized mode must be paired with a reported integer byte size
from 0 through 2^53 − 1. **Encrypted**, **signed only**, and **neither**
are entry-level reports only. PBS must explicitly supply `none` to report
**neither**. Missing size, missing mode and unrecognized mode remain
separate. Entries with unsafe or duplicate names are withheld. Other names and lists with
unusable or omitted evidence cannot provide a complete view. The manifest's
own synthetic entry is excluded from the review. The contents limit remains
128 entries per snapshot, and snapshot processing keeps the existing byte,
row and displayed-window limits. A disputed timestamp cannot yield a
mode line or filter match. The existing partial-response warning still applies;
no result covers omitted snapshots.

Opening the review, changing its options and opening existing contents do
not re-read anything. A reload or leaving this exact list retires the view;
route cover, backgrounding and disconnect retire its session. A denied or
rejected reload cannot show the earlier observation.

No archive is opened, and the review stores no file names, paths, keys,
fingerprints, notes, owners or checksums. It does not identify or test a
key, declare a snapshot unencrypted, check file contents, or establish
what could be recovered.

## Pinned contract

The [official PBS 4.2.8-1 source tree](https://git.proxmox.com/?p=proxmox-backup.git;a=tree;hb=78f77d53718b351bebacfa4f56f85134616e0b02)
uses [the existing scoped snapshot traversal](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/api2/admin/datastore.rs#L508-L609).
[The pinned file-list builder](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/tools/mod.rs#L48-L177)
reports optional per-entry modes. It gives the manifest itself a synthetic
mode and can list directory entries with no mode when manifest data is
missing or unreadable. The server depends on
[`pbs-api-types` 1.0.20](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/Cargo.toml).
Its pinned official [`BackupContent` fields](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/src/datastore.rs#L758-L782)
and [`CryptMode` serialization](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/src/crypto.rs#L11-L26)
are the basis for the allowlist. The schema default is not an observation
when the optional field is omitted. Synthetic checks do not establish
patch-level live behavior or Android-device acceptance.
