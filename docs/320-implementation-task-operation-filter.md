# Filter recent tasks by operation

In **Tasks → Refine recent tasks → Operation**, search by the display name
or the Proxmox worker identifier. **Start VM (qmstart)** and **Start
container (vzstart)** are separate choices. Selecting an operation matches
its exact identifier and combines with search, state, node, actor, and
start time. **All operations** or **Clear filters** removes the selection.

Choices come from the already-loaded server task snapshot. If an operation
disappears after a refresh, the active filter is marked not visible rather
than silently widened. Connection changes reset the selection. Neither
filtering nor opening the picker sends a request, changes task permissions,
or alters the separate session task list. An empty filtered result is not
proof that a task did not run.

Unit and narrow-screen large-text widget tests cover exact operation
identity, label search, unavailable choices after refresh, and clearing.
Live and physical-device release acceptance remains separate.
