# Reject ambiguous node storage observations

VirtHelm 0.1.202 keeps a single observation per exact node and
storage ID. All copies of a repeated ID on one node are omitted
even if the first copy is malformed. A row that explicitly names a
different node is not relabeled as a local pool. Whitespace aliases
cannot make a second row appear to identify an independent pool.

The node-scoped [Proxmox storage index](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Storage/Status.pm)
is still used as before. A storage ID reported once on each of two nodes
remains two separate observations, not a duplicate or a combined total.
Independent valid rows remain visible. Omissions use the existing
partial-storage warning and cannot establish complete capacity or backup
destination evidence. No permissions, endpoints, polling, or writes
changed.

Synthetic gateway coverage includes duplicate rows, malformed aliases,
explicit wrong-node claims and independent shared storage. Live
Proxmox 8.4/9.2 and physical phone testing remain open.
