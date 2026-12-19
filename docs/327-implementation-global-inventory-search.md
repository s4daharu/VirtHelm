# Search resources across the current inventory

Use **Search resources and workspaces** in the top bar from any main tab. Enter a guest
name or VMID, node name or storage ID. Matching ignores case and surrounding
spaces. Exact names and IDs appear before partial matches. A guest’s kind,
VMID and node distinguish similar names. Shared storage is listed once per
node, so users can choose the right detail screen. Going back keeps the
query until the search closes.

Search uses the active connection’s fresh, complete foreground inventory.
It never queries another profile, reads the offline cache, saves searches
or sends a request. The regular detail screens and their action checks
are unchanged. Missing or ambiguous identities are excluded. If storage
data is incomplete, the search explains why storage is excluded while
guests and nodes are still searchable.

The local index scans every loaded row rather than truncating the list or
missing a later duplicate. It is reused only for the same inventory and
visible storage objects. Filtering is linear and the list builds rows
on demand.

A normal refresh keeps the query but hides results until the next complete
observation in that session. Each tap must still match the displayed
observation and the exact resource in it. Backgrounding,
network loss, or switching or reopening a connection invalidates the
search. A stale or partial inventory cannot supply results.

Synthetic Flutter tests exercise the shell, detail routes, isolation and
refresh races, including layouts at 320 dp and 200% text. Live PVE 8.4/9.2
and physical Android/TalkBack acceptance remain separate.

## Find a workspace

Type a destination or alias: **inventory** opens Browse guests, **tasks** opens
Task history, **alerts** opens Incident center, **preferences** opens App
settings, and **profiles** opens Connections. Matching workspaces appear above
the current connection’s resource results. A guest named “Tasks” is still a
separate guest result. Searching or pressing Enter never runs a command.

Only choosing a workspace navigates. Tab choices close search; Connections
opens the normal management page and Back returns to the original tab. No
profile is activated and no new server lookup is needed. Back from a resource
still returns to its search query. The original inventory freshness,
foreground and connection checks apply to these shortcuts too; ordinary tab
navigation remains available when live search is not. No search history or
query is saved.
