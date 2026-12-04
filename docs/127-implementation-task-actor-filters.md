# Local recent-task triage (0.1.84)

This completes a bounded source slice of TASK-005/F09/F17. The Tasks screen
filters the already-loaded recent server rows by exact actor, node, state and
text. The actor picker is searchable and lists only identities already returned
to the current session. A user and that user's API tokens are separate choices.
Unknown or malformed attribution does not become a guessed user.

The [upstream node Tasks implementation](https://github.com/proxmox/pve-manager/blob/master/PVE/API2/Tasks.pm)
returns a `user` and can split an API-token identity into `user` and
`tokenid`. The parser accepts those structured fields and a fully qualified
identity when already present; it neither decodes identity from UPIDs nor adds
a server-side filter parameter. Returned rows remain scoped by Proxmox ACLs.

The task index is transient, uses only the current response, and preserves
server order. Refresh never widens an actor or node filter just because that
value disappeared. Clear filters is available even when the list is empty.
Switching profile or reconnecting clears the filters, and an open picker
redacts the previous connection. Task-history warnings remain visible and
the unfiltered **This session** list continues to expose uncertain operations.
The fixture also uncovered clipped Home incident counts at 200% text; those
counts now wrap without compressing their labels.

No network request, new permission, persistent actor or search storage,
notification, log behavior, or task operation is introduced. The 200-task
widget fixture exercises the actor picker and partial refresh at 320dp/200%
text. Synthetic tests are not PVE 8.4/9.2 ACL, TalkBack or frame-timing evidence.
