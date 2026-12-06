# Synthetic inventory and connection-isolation acceptance

VirtHelm 0.1.158 adds an offline regression suite for the existing
API-token inventory flow (AC-02 and AC-03). It runs the real
`AppController`, `ProfileRepository`, `DioPveGateway` and JSON parsers against
hand-authored responses labeled 8.4 and 9.2. These are not captures from
either PVE release and do not establish compatibility.

```sh
cd app
flutter test --no-pub test/pve_inventory_acceptance_test.dart
```

Run after the [normal bootstrap](../AGENTS.md). The same tests run in the
full Flutter CI suite.

| Case | What is checked |
| --- | --- |
| Both version labels, with complete or restricted supplemental visibility | Exact QEMU/LXC identity, CPU fraction, bytes, age and timestamps; usable storage and task results survive a simulated 403 on a second node. Malformed storage is labeled separately. |
| Switch while the first profile's storage result is held in flight | Both fixtures deliberately reuse a node, VMIDs and a UPID. The switch clears the old view, the old adapter closes, and the late result cannot replace the new profile's inventory, storage or tasks. |
| 401 after a successful refresh | The previous inventory is no longer fresh. There are no retries or supplemental reads. Both opted-in display caches for that profile are cleared, another profile's caches remain intact, and only a later successful read restores freshness. |

The test's in-memory HTTP adapter allows only the expected HTTPS origin,
fixture token header and GET routes. It checks bounded task query parameters,
no redirect following, and no cookie or CSRF header. No sockets, real tokens,
devices or cluster changes are involved. App behavior is unchanged.

Remaining: real restricted ACL/privilege separation and field capture on
disposable PVE 8.4/9.2, certificate and device lifecycle checks, ticket
auth isolation, and the separate mutation and physical Android gates.
