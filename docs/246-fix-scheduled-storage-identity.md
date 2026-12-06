# Keep scheduled storage thresholds tied to the reporting node

VirtHelm 0.1.203 only uses an exact string storage ID for a scheduled
threshold sample. Leading or trailing whitespace, non-string IDs,
duplicates within a node response, and an explicit mismatch with the
requested node make the scheduled storage read incomplete. A missing
node field is accepted, and the same shared storage ID can still appear
once per node. This matches the attribution safeguard in the
[foreground storage overview](245-fix-storage-inventory-identity.md).

An incomplete storage read contributes no storage samples: it cannot
open or clear a storage alert. Existing active state is retained and
any pending confirmation window is reset by the existing missing-sample
policy. Other scheduled check types, notification options, API paths,
credentials, and cadence are unchanged.

JVM fixtures cover matching and foreign nodes, duplicate and aliased
IDs, non-string values, and separately observed shared storage. No live
Proxmox or physical Android WorkManager testing was performed.
