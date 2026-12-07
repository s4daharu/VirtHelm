# Compare backup job inclusion with visible archives

From **Home → Backup schedules → Inspect inclusion**, a matched guest in a
job report with a complete guest list can open **Check visible backups**. The report still shows
configuration and reported volume inclusion, not backup results. The archive
view is a separate read: a visible archive does not prove that this schedule
produced it or that it can be restored.

Inclusion and job-gap reports share the same foreground matching rules:
only a unique inventory VMID of the exact QEMU/LXC kind, with a current
archive scan scope, can open the comparison. Incomplete guest lists, mismatched
kinds and ambiguous inventory identities do not link. A refresh, loss of read
access or replaced report expires earlier actions, including callbacks already
drawn on screen. The destination checks the captured scope again. There are
no new endpoints, permissions, writes or automatic archive reads.

Widget tests cover the exact guest and storage, mismatch, partial inclusion,
stale callbacks after report reload and inventory refresh during a pending
read. Live Proxmox ACL and physical Android acceptance remain open.
