# Do not scan retained backup storage after a failed refresh

VirtHelm 0.1.228 offers **Compare backup storage** only when the guest
and storage readings belong to the same current inventory refresh.
A failed storage read may leave old rows visible elsewhere as stale
history; those rows cannot start a comparison. A fresh partial response
still allows a bounded scan of the returned eligible targets and stays
labeled partial.

The scan also carries the foreground connection session, so changing
sessions expires its results and errors. The existing six-storage cap,
two-at-a-time limit, and read-only policy remain unchanged.

Synthetic tests cover an old target retained after a failed refresh,
recovery with a different target in a partial response, denied sources,
network loss, and current authentication failures. No API, storage
permission, or restore capability was added. Live PVE and physical
Android checks remain open.
