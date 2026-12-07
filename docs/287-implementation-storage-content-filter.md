# Filter loaded storage names

In **Storage → Overview → Installer media** or **Guest volumes**, choose
a content type. A list with multiple loaded names provides a
case-insensitive **Filter loaded names** field. Clear it to see the full
loaded list again. A search with no matches is distinct from an empty,
partial, or denied server response; partial-response notices remain
visible while filtering.

The filter uses only names already checked and in the 256-row display
list. It does not send the query to Proxmox, read omitted rows, expand ACLs,
or expose additional fields. The query clears on reload, type change and
loss of the current observation. It is not stored and keyboard
personalization is disabled.

Narrow-screen, large-text widget tests cover both entry points, name
matching, clear, no result, partial evidence, denied reload, stale replies
and access loss. The read-only storage API, scan bounds, and physical and
live ACL acceptance gates are unchanged.
