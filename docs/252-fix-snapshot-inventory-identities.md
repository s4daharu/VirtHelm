# Exclude ambiguous snapshot identities

VirtHelm 0.1.209 omits every row sharing a normalized snapshot name,
including conflicting rows claiming to describe the current state.
Other usable rows and reported parent references remain visible.
Ambiguous rows are counted with unusable records; a locally truncated
response is also incomplete. An incomplete list with no usable rows
never asserts that Proxmox has no snapshots.

Incomplete listings are read-only for rollback and deletion. The
existing on-demand GET, bounded result size, action privileges and
fresh preflight remain in place. Snapshot creation still performs
its own complete name check before submission. Synthetic tests
exercise duplicate and whitespace-equivalent records, including
conflicting RAM-state metadata, and unavailable review from partial
results. Live ACL and physical device acceptance remain open.
