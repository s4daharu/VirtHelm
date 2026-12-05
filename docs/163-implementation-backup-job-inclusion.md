# Read-only backup job inclusion

In VirtHelm 0.1.120, open **Home → Backup schedules → View included guests**
on a configured job. The app uses only the selected job's
[`GET /cluster/backup/{id}/included_volumes`](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Backup.pm)
endpoint. It requires the same root `Sys.Audit` access as the schedules
directory. Proxmox filters the guest list by `VM.Audit` on each guest;
empty or incomplete results are not evidence that the job covers nothing.

The app shows VMID, QEMU/LXC/unknown type, and counts of volumes reported
as included, excluded, or unreadable. Unavailable volume details remain
unknown instead of being treated as zero. No guest names, volume names,
reasons, raw responses, or credentials are shown or saved. The first
200 guest rows and 64 volume rows per guest are checked; duplicate
identities and unreadable rows are signposted. Leaving the connection
scope clears the view and rejects delayed results.

This is configuration evidence, not proof that a backup ran, that a
volume can be restored, or what storage pruning will do. No operation
can edit or run a job. Storage-level retention defaults are not fetched:
the [per-storage configuration GET](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Storage/Config.pm)
requires `Datastore.Allocate` in the reviewed source, and the index returns
broader configuration. Do not broaden token privileges for this view.
Restore execution is separate work. Synthetic validation covers the GET,
allowlist, malformed data, context changes, and large text. Live
Proxmox 8.4/9.2 ACL and physical Android checks are pending.
