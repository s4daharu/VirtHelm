# Backup destination observations

VirtHelm 0.1.123 adds **Check destination** to backup schedule cards.
It compares the reported storage ID with the current storage inventory.
A reported node restriction is matched exactly. If no restriction is
reported, the view lists matching visible node observations, not every
possible executor. An unreadable restriction cannot fall back to another
node. No default destination is guessed.

Each row shows the reported enabled/active flags and whether backup
content is listed. Empty or unreadable content metadata is unknown,
not an unsupported capability. Duplicate node/storage observations are
omitted. The view shows at most 32 matched nodes after checking at most
4,096 storage rows, and marks incomplete evidence. Not observing a
destination does not prove it is unavailable.

Storage evidence must come from a successful read for the current
inventory revision, connection, network and authentication state.
Opening the view does not call Proxmox. An explicit refresh uses the
existing inventory path. Failed or obsolete reads cannot present carried
rows as current. The route never edits a job or checks storage capacity
needed by a backup, effective job privileges, or backup success.

Synthetic model, controller and large-text widget tests cover exact node
matching, ambiguity, failed reads and network changes. Physical Android
and live PVE 8.4/9.2 storage/ACL validation remain open.
