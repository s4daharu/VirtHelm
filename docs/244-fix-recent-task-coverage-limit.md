# Report known omissions in recent task history

VirtHelm 0.1.201 reports when recent task rows were discarded by the
local per-node or combined limits. Previously, a combined list could
silently drop valid rows while appearing complete. Known omitted rows
make the task section partial and prevent prior failed-task evidence
from disappearing solely because it was not in the retained slice.
A subsequent complete read still reconciles that earlier evidence.

The existing limits remain 20 rows per node and 60 rows overall. Equal
start timestamps now sort by node and full UPID, not arrival order.
Records beyond the per-node processing cap are unexamined, not marked
malformed. Exactly filling a cap does not establish that older server
records exist; this change only reports demonstrable local omissions.

The existing coverage message applies to Tasks, Home incidents, and
Backup evidence. No new requests, permissions, background behavior,
or mutations were added. Gateway and controller fixtures cover limits,
stable order, and retention. Live and physical validation remain open.
