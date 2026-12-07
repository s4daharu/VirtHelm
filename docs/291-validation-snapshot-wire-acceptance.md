# Socket-free snapshot lifecycle acceptance

The AC-04/05/06/08 fixture drives the real controller and Dio gateway
through snapshot deletion and stopped-only rollback for both QEMU and
LXC with synthetic PVE 8.4 and 9.2 version labels. The in-memory adapter
rejects requests outside the fixture's exact authenticated origin,
method, path and query. No network sockets or live credentials are used.

The suite checks the exact preflight sequence, named snapshot and guest,
absence of force or start flags, one simulated submission, initial
running task, and a guest lock that holds through a terminal task until
the new inventory read completes. An unrelated permission path,
ambiguous snapshots, or a changed live state prevents submission.
A lost delete response remains ambiguous and cannot replay after refresh.

These checks supplement the separate confirmation-dialog fixtures.
They do not establish actual PVE compatibility, backend behavior,
device acceptance, or destructive-operation approval. App behavior,
permissions, and supported operations are unchanged.
