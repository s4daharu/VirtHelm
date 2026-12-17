# Keep PBS content reads within the visible datastore list

The [Backup Server browser](180-implementation-pbs-browser-preview.md)
now applies the same datastore check to namespace, backup group and
snapshot reads that it already applies to garbage collection,
verification and prune status. A valid datastore name alone is not
enough: it must be present in the current session's usable datastore
preview. A name that was not listed or that disappears on a list
reload is rejected without sending that content request. The gateway
does not guess a default or fall back to another datastore. Reload
replaces the previous preview and cancels pending reads; a late older
list cannot make its datastores visible again.

This is a client-side scope check, not a claim about PBS permissions.
It adds no request, permission, server change or live acceptance.
The namespace and group query identity, HTTPS origin, version gate,
response bounds and foreground cancellation rules are unchanged.
Offline fixtures cover off-list and removed names, failed reload and
retry, an older list that finishes late and the existing read path for
a visible datastore.
