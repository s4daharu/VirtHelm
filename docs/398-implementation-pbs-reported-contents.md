# Reading the reported contents of a PBS snapshot

In **Browse Backup Server → Datastore → Namespace → Backup group → Snapshots**,
expand **Show reported contents** on a recovery point. The summary explains
what kinds of entries this snapshot already reported: fixed and dynamic
indexes, the manifest filename, other blobs, and other names. It counts
entries with an explicitly reported integer byte size from zero through 2^53 − 1,
but does not total those sizes or show filenames. This contents panel does
not display encryption evidence. The separate
[reported encryption review](pbs-reported-encryption.md) counts allowlisted
entry modes from the same list. Neither view retains checksums, notes, key
metadata or owners. The separate [two-point comparison](pbs-snapshot-comparison.md)
uses the same reported categories, but withholds all paired counts when
either entry list cannot be interpreted without omissions or the snapshot
response is partial or ambiguous. It never matches names across snapshots.

## What the list means

* PBS 4.2.8-1, upstream-authored commit
  [`78f77d53`, scoped snapshot traversal](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/api2/admin/datastore.rs#L508-L609),
  calls a [snapshot row helper](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/tools/mod.rs#L110-L181).
  Its [file list builder](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/tools/mod.rs#L48-L108)
  combines manifest entries, the manifest filename, and other directory
  entries. If the manifest is missing or unreadable, a snapshot row can still
  report directory filenames without other metadata.
* Categories describe filename suffixes, not file contents. A manifest
  filename is **not** a validated manifest. A size on one entry is not the
  size, allocation, coverage, or recoverability of a guest.
* Missing, unrecognized, and explicitly empty lists are different. No counts
  are shown above 128 entries. Within that limit only distinct safe ASCII
  basenames up to 255 characters are counted. Each occurrence of a duplicate
  and each malformed entry is omitted; the view reports how many. Unknown
  fields and raw names do not enter the UI model.
* The existing request selects the datastore, namespace and backup group.
  VirtHelm rejects rows that contradict that selection; optional store and
  namespace echoes may be absent. Only visible, unambiguous timestamps can be
  inspected; a duplicate in the scanned tail also prevents inspection.
  Selecting, expanding and collapsing are local operations. Reloading,
  covering or leaving the route, changing scope, backgrounding, and
  disconnecting retire the old response. No local history is kept.
* No new API, scope, permission or storage is needed. The action never
  opens, downloads, verifies or restores an archive or its members.
  This is not an integrity check or evidence of restore readiness.
