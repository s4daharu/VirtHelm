# Compare visible guest backup archives across storage

In VirtHelm 0.1.121, open a live guest’s **Recovery → Backup evidence →
Compare backup storage**. The view checks archive visibility for the exact
guest node, type and VMID using the existing
[archive visibility GET](90-implementation-guest-backup-archive-read.md).
No new endpoint or permission is introduced. It includes read-only QEMU
and LXC workloads, not templates or cached guests.

The comparison checks up to six eligible storage IDs on the current
node, sorted by ID. No more than two reads run at once. Stores that do
not qualify are not queried. Unchecked, denied, unavailable and partial
sources are distinguished; an incomplete storage inventory is also
reported. Conflicting duplicate timestamps, missing timestamps, and
timestamps more than five minutes ahead of the scan clock cannot rank
as newest. Ties across stores are shown together. A schedule or a
successful task is not used as evidence of archive presence.

Data stays in the open route and belongs to its exact live inventory,
storage observation, profile, network and authentication state. A
change rejects old results and stops subsequent batches. The app does
not compare other nodes, inspect archive contents, verify PBS integrity,
or perform restoration. For additional eligible stores, use the
existing per-storage archive browser.

Synthetic tests cover partial responses, bounds, permission rejection,
network loss and the entry point at 200% text. Physical Android and live
Proxmox 8.4/9.2 storage/ACL checks remain open.
