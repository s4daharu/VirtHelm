# Keep offline observations scoped to the saved connection

VirtHelm 0.1.118 checks queued offline writes against the exact connection,
local configuration, network epoch, authentication epoch, and inventory
observation that produced them. This applies to both the optional counts
and the separately opted-in identity snapshot, including when one write
finishes after the connection or credentials change.

Configuration edits and credential replacement invalidate the old in-memory
marker inside the same serialized queue that writes cache records. Auth
rejection clears both cache records in one queue operation for the matching
configuration. An inventory request started before observed auth loss cannot restore freshness
or either cache. A stale cleanup cannot erase a newly authorized configuration.
After local configuration storage fails, the old marker is also invalidated
instead of assuming the credential write or rollback succeeded.

The tests pause a refresh between the two writes and rotate its token,
then verify that reactivating the updated connection can save again. They
also check queued writes and on-demand cache clearing across a configuration
edit. No storage schema, retention period, consent, API endpoints,
permissions, or Proxmox mutation behavior changed. Real server and
physical-device acceptance remain separate.
