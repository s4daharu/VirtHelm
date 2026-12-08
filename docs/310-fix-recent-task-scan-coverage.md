# Check recent-task identities beyond the display window

Recent task history requests 20 rows per node. If a node returns extra
rows, a repeated full UPID in that tail can dispute a result in the first
20, even if the tail's other fields are malformed. That task is no longer
shown as running, failed, or successful in Tasks or used as backup and
incident evidence. Tail rows are never promoted into the visible list.

Identity checks inspect at most 80 rows per node. An oversized reply
contributes no tasks and is marked incomplete; independently checked
nodes remain visible. The 20-row node and 60-row combined display caps,
GET query, sort order, and partial-read incident retention are unchanged.
This checks only returned rows, not history withheld by the server.

A simulated HTTP response tests an exact-bound tail conflict, a malformed
peer, an oversized response, and unaffected rows on another node. Live
Proxmox, restricted ACL, and physical Android gates remain open.
