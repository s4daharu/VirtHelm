# Inspect a PBS prune job’s configured retention

In **Browse Backup Server → datastore → Read prune jobs**, choose **Inspect
retention rules** on one visible job. The view uses that job’s configuration
from the existing read; opening it sends no request. The configured namespace
is the starting namespace, not a list of affected groups.

The six **keep** fields are independent optional positive integers. A missing
field is **Not reported**; an explicit zero falls outside the documented range.
Malformed values and values above the app’s exact-integer limit (2^53 − 1) are
not confirmed. Additional namespace levels are separate: zero means the
starting namespace only; an explicitly reported depth cannot exceed seven
minus the starting namespace depth. VirtHelm does not fill in missing fields.
A disabled job can still report configured rules. A job’s last result is a
separate observation.

This is not a dry run or a determination of effective retention. It does not
list snapshots to remove, count actual copies kept, estimate reclaimed space,
assess integrity, change a policy, or start a prune. No credentials, comments,
raw configuration, or rules are saved. Permissions and read bounds are unchanged
from [the prune job list](358-implementation-pbs-prune-job-summaries.md).

## Compare two visible policies

In **Read prune jobs → Compare two prune policies**, explicitly select a
different job for A and B. The picker uses the complete, unambiguous bounded
list already loaded for the selected datastore; a denied, truncated, malformed
or duplicate response cannot be compared. “Complete” here refers only to the
returned list: PBS filters by the token’s namespace privileges. No second GET,
policy mutation, additional ACL, or persistent storage is involved.

The displayed UTC observation time is when the app received this list, not when PBS last edited either job. Each job keeps its own namespace anchor, schedule presence (not its expression
or next execution), and enable flag. An omitted disable flag uses the documented
PBS default, distinct from an explicit false, true, or malformed flag.
Only valid reported keep numbers are compared. Missing or unconfirmed values
are shown separately, never equated. Additional depth is compared only from
identical anchors; two zeroes in different namespaces do not establish the
same scope. Back dismisses an open job picker before navigating and preserves the current pair. Closing the comparison clears the selections; refreshing, leaving
the scope, covering the route, or disconnecting invalidates the old read.
The two configurations do not determine schedule equivalence, actual kept or
deleted backups, effective coverage, or the outcome of any job.

## Source and acceptance boundary

PBS [4.2.8-1 source tree](https://git.proxmox.com/?p=proxmox-backup.git;a=tree;hb=78f77d53718b351bebacfa4f56f85134616e0b02):
the [upstream handler](https://git.proxmox.com/?p=proxmox-backup.git;a=blob;f=src/api2/admin/prune.rs;hb=78f77d53718b351bebacfa4f56f85134616e0b02)
([exact source mirror](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/api2/admin/prune.rs#L40-L88))
checks each job’s namespace ACL and the requested datastore, then returns its
configuration alongside scheduling status. The [server dependencies](https://git.proxmox.com/?p=proxmox-backup.git;a=blob;f=Cargo.toml;hb=78f77d53718b351bebacfa4f56f85134616e0b02)
([exact source mirror](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/Cargo.toml))
reference [PBS API types 1.0.20](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/Cargo.toml).
See the [flattened response types](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/src/jobs.rs#L783-L963)
and [field ranges](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/src/datastore.rs#L90-L173).
The [namespace depth check](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/src/datastore.rs#L1043-L1054)
accounts for the starting namespace. The [PBS manual](https://pbs.proxmox.com/docs/proxmox-backup-manager/man1.html)
also documents the six keep fields and namespace depth. Synthetic checks do not
replace live PBS ACL/version or physical Android acceptance.
