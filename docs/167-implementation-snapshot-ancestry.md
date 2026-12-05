# Read-only snapshot ancestry

In VirtHelm 0.1.124, open a guest’s **Recovery → Snapshots**, load snapshots,
then tap **View ancestry**. The view uses the existing QEMU/LXC snapshot
list’s reported parent links. It does not make another API request or alter
snapshot creation, rollback, or deletion.

Readable branches are shown parent-first. Each row shows its reported
parent and branch depth when known. The display does not infer a root
from an unreadable, missing, duplicate, or cyclic parent. Proxmox’s
`current` entry is shown separately and never becomes a restore point.
A truncated list or omitted rows cannot imply a complete tree. The walk
is iterative and bounded to 500 entries, and deep branches use a capped
visual indent with the actual depth written out.

The ancestry view belongs to the exact loaded snapshot list and the
guest’s fresh inventory, connection generation, network and auth state.
It is redacted when that observation changes. Snapshot mutations still
use the existing operation dialogs and checks. No new permission or
endpoint is introduced.

Synthetic tests cover branches, ambiguous and unavailable links, deep
lists, and redaction at large text. Live PVE 8.4/9.2 and Android TalkBack
testing remain open.
