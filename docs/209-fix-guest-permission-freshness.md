# Guest Access only shows current permission hints

VirtHelm 0.1.166 clears the permission report in **Guest → Access** when
the authenticated connection, foreground session, or exact guest
inventory changes. No previous report returns when a valid scope
comes back. Load the hints again to check the current token.

Configuration and Access now use the same screen-side lifecycle for
explicit reads. Each report keeps a separate request and snapshot.
Changes in scope discard late data or errors, including a token
rejection that belongs to an obsolete read. Network loss disables
the load button until a fresh authenticated scope is available.

The existing [exact-guest permissions GET](80-implementation-guest-permission-hints.md)
and limited privilege presentation remain unchanged. No new API route,
permission grant, persistence or action gate was added. These are
reports from Proxmox, not permission to execute an action.

Synthetic tests cover clearing a loaded report, rejecting a late
reply after the view becomes available again, and ignoring a delayed
401 after backgrounding. Live ACL changes and physical Android
lifecycle/accessibility still need separate validation.
