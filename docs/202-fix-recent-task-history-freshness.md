# Keep recent task history current through interrupted refreshes

VirtHelm 0.1.159 discards late recent-task responses after a connection
switch, network loss, or token rejection observed during the same refresh.
The storage and recent-task reads use the same inventory observation,
including the connection generation, inventory revision, network epoch and
authentication epoch. An outdated response cannot replace the task list,
remove the last-observed task failure, or clear the freshness warning.

The Tasks page keeps previously observed history with a visible warning
until a new, current read can replace it. A successful partial read still
reports its own access or availability gaps. Session task tracking remains
separate. Nothing is persisted or sent to Proxmox beyond the existing
reads; no endpoint, credentials, permissions, or action policies change.

[Socket-free regressions](201-validation-synthetic-inventory-acceptance.md)
exercise both an interrupted network and an authentication rejection from
the parallel storage read, with a delayed task reply. They also confirm
the next valid refresh clears the warning and updates task evidence.
Physical Android and live Proxmox network/ACL checks remain open.
