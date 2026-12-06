# Expire node performance history when read access ends

VirtHelm 0.1.199 ties each node history read to the validated connection
and exact, unique node. Network loss, authentication loss or changed
connection configuration clears loaded charts, the sample table and the
peer comparison. A delayed reply or old authentication error cannot
affect the recovered session. The existing fresh-inventory checks for
choosing and comparing a peer are unchanged.

After recovery, Load history starts a new explicit read. No new network
calls, permissions, persistence or writes were added. This scope is Node
Performance only; the storage equivalent is documented in
[241](241-fix-storage-history-read-session.md).

Synthetic controller fixtures cover old data and old 401s after recovery;
widget fixtures cover redacting the table and excluding a delayed peer
response after reloading the primary node. No physical or live tests.
