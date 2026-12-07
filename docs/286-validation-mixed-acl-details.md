# Synthetic mixed-ACL acceptance for detail reads

This extends the [inventory acceptance suite](201-validation-synthetic-inventory-acceptance.md)
from connection and inventory to explicit detail reads. It uses the
production controller and Dio gateway with a socket-free HTTP adapter. Both
8.4 and 9.2 labels run the same two synthetic visibility scenarios. These
are fixture labels, not independently observed server release behavior.

| Detail | Visible fixture | Limited fixture |
| --- | --- | --- |
| Guest Access | The QEMU and LXC reports both contain their exact VM path and the audit privilege; a propagation value of zero does not mean no privilege. | The QEMU report still succeeds. The LXC path is missing, so the sibling QEMU grant cannot count as LXC evidence. |
| Storage ISO content | The requested pool's ISO shows its byte size. A row from another pool is withheld and marks the result partial. | HTTP 403 is an explicit denial, not an empty successful list. |
| Task Details | Status and a bounded second log page are available. An out-of-page row is omitted and counted as malformed. | The allowed task status remains available even though the log is denied. The denial is not an empty log or an expired API token. |

A delayed status reply from the first profile must not trigger a log
request after switching to the second, even when the same node and task
identifier are visible on both. A new explicit inspection on the current
profile returns only that profile's line. The fixture asserts the exact
read paths, page parameters, origin and per-profile token, and rejects
request bodies, redirects, cookies, writes and unlisted routes.

This is local AC-02 session and AC-03 identity evidence. There are no new
APIs, permissions, mutations or runtime behavior changes. The live
[PVE-H01 and PVE-H02 checks](278-release-acceptance-handoff.md), physical
Android acceptance and independent review remain open.
