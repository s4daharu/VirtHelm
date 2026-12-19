# Compare reported installed packages on two nodes

Open **Node → Inspect → Package versions** to read that one node. Choose **Compare with another node** to see other online node names from the current inventory. Opening the comparison or paging through names does not contact a peer. Choose **Read peer: …** to start one read of its selected package list. The existing transport may retry a transient GET failure within its usual bound; it never starts a poll or reads other peers. Each side shows when its response was accepted, in UTC; this is not an atomic cluster snapshot.

Both reads use the existing node-specific [package versions endpoint and Sys.Audit permission](189-implementation-node-versions.md). Permission on the first node does not establish permission on the peer. A denied or failed read removes the previous peer result.

* **Different** and **matching** compare reported installed-version strings for the same package name. No Debian version ordering is implied.
* **In one list only** means that the other selected list did not report that installed package. It does not prove the package is absent from the host.
* Running kernel and manager strings are shown separately, with missing values labeled **not reported**. The comparison does not use candidate versions or determine compatibility, update availability, reboot requirements, or readiness.

The comparison needs two complete, bounded responses. The existing parser scans up to 1,024 rows for conflicting names; a response above the 192-row display bound, malformed installed evidence, or a duplicate package name suppresses comparison counts. The peer picker requires an unambiguous current node roster of at most 1,024, including exact names and any supplied typed identities. Six peer names and six package comparisons are displayed at a time.

Navigating away, losing foreground or unlocked access, refreshing inventory, changing the launching node/connection, or passing the original evidence deadline invalidates the comparison. Reload or reopen from a fresh node overview when needed. This feature does not poll, persist, export, install packages, issue shell commands, or contact any node without a manual read.
