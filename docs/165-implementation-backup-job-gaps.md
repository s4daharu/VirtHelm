# Guests outside configured backup jobs

VirtHelm 0.1.122 adds **Home → Backup schedules → Guests outside jobs**.
It uses the parameter-free
[Proxmox `GET /cluster/backup-info/not-backed-up` report](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster/BackupInfo.pm).
Despite the upstream path name, the reviewed implementation compares
configured vzdump job definitions, including disabled jobs. It does not
inspect backup storage, recognize successful job runs, or check recovery
readiness. An empty report is not evidence that all guests are backed up.

The server checks `Sys.Audit` at `/` and filters guests by per-guest
`VM.Audit`. The app shows only QEMU/LXC kind and VMID. A local VMID filter
does not refetch. The request is on-demand; results are bounded to 500
server rows, and ambiguous duplicates, malformed records, and truncation
are signposted. Denied, unavailable, empty, and no-filter-match states
remain distinct. Profile, network or auth changes redact existing data
and reject late responses. Nothing is stored or exported, and there is
no path to edit or start a job from the report.

Synthetic tests exercise the GET, parser bounds, distinct denial,
filtering at 200% text, and a delayed response after reconnection.
Live PVE 8.4/9.2 ACL and device accessibility checks remain open.
