# Search resources across the current inventory

Use **Search resources** in the top bar from any main tab. Enter a guest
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
