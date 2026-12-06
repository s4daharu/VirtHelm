# Keep guest configuration tied to current evidence

VirtHelm 0.1.165 clears the reviewed guest configuration and field search
when that view loses its connection or inventory scope. Previously, the
Configuration tab could keep rendering the last read after the network
went away, or apply a response arriving from before an inventory refresh.

The explicit load requires a foreground, current authenticated session
and a fresh, unambiguous inventory for exactly one guest. Both the
controller and the tab compare the captured scope again before applying
success or errors. Backgrounding, refresh, expired inventory, authentication
or network loss and changed guest identity invalidate the observation.
When a current scope returns, the old snapshot and search stay cleared.
The user can load the new snapshot explicitly.

The [same allowlisted configuration GET](79-implementation-guest-configuration-read.md)
and display fields are used. No new requests, writes, persistence, raw
configuration exposure, or automatic reload are added. Existing tests
now distinguish 403 from 401 and cover delayed results after network loss
and data failing to return
after a scope is lost and restored. Live dual-version ACLs and physical
Android accessibility still require separate checks.
