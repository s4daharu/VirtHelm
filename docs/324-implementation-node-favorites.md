# Favorite nodes without changing warning priority

Star a node from **Home → Nodes** or **Browse nodes**. Browse nodes lists
starred nodes first, including while filtering. Home keeps nodes that
aren't explicitly online ahead of healthy nodes; within each group it
prioritizes favorites. Favorites never hide a warning or filter out another
node.

The star is a local preference scoped to the saved connection and endpoint.
It is not a Proxmox setting and does not send a server request. Cached-only,
missing, or ambiguous node identities cannot change it. Switching a
connection, changing its endpoint, or removing it cannot carry its favorites
to another cluster.

Automated checks cover sorting, search, connection isolation, stale targets,
and narrow layouts with large text. They do not stand in for physical
TalkBack acceptance.
