# Review guest power actions

VirtHelm 0.1.154 adds **Guests → Review guest power**. Pick a single
action and up to ten visible VMs or containers. Selection is explicit:
search narrows the list without selecting or deselecting any workload.
Review shows the connection, observation time, operation, exact node,
kind and VMID, reported state, and a per-workload finding.

This is local planning only. It makes no additional Proxmox request,
does not check permission or live guest state, and cannot submit anything.
It flags ambiguous identities, in-app operation locks, nodes not confirmed
online and states incompatible with the chosen action. A match indicates
only that the reported state was compatible; it is not permission or
authorization. Start uses reported stopped; shut down, reboot and force
stop use reported running. Templates are excluded.

Review uses a fresh, clean foreground inventory for one exact session.
A refresh, connection change, invalid inventory or backgrounding expires
the draft; select from a fresh observation rather than rebinding a VMID.
No selection or review is persisted. Existing single-guest operations
and their authorization checks are unchanged.

This covers AC-07's local per-target review foundation only. Live
authorization, batch submission, reconciliation, and physical Android
accessibility acceptance remain open.
