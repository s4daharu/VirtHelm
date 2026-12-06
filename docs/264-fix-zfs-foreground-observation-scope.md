# Expire ZFS pool readings with the node observation

VirtHelm 0.1.221 uses the same foreground node observation scope for
**Node → Inspect → ZFS pools** as for services, disks and certificates.
Pool rows are hidden when the app leaves the foreground or the inventory
observation expires. The old screen stays expired after resume; reopen
it to make a new read. Resume itself does not fetch pools.

An in-flight result belongs to its original observation. A late 401
after resume is discarded rather than invalidating the new observation;
an accepted 401 in the current scope still invalidates the connection.
Existing network, profile, authentication and exact-node checks remain.

A widget fixture demonstrates that a loaded row previously remained
visible in the background and now clears. It verifies a disabled reload
after resume and exactly one new read on reopen. A held-response fixture
checks a late 401, and the network-loss fixture remains in the suite.

The existing [ZFS read contract](174-implementation-zfs-pools.md), read
permissions and absence of ZFS controls are unchanged. Physical Android
lifecycle and live PVE/ACL checks remain open.
