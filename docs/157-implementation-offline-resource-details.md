# Cached Guest and Node details

VirtHelm 0.1.114 adds the first offline detail slice for F12/CORE-04. On a
connection with cached inventory explicitly enabled, Home, Guests and Browse
nodes can open a separate, display-only summary from the saved inventory.

- Guest details show cached kind, VMID, template flag and status, plus the
  exact node's cached status when present. Node details show the last observed
  status and VM, container and template counts in that saved snapshot only.
- The route shows when data was observed and expires at 24 hours, if the cache
  is replaced or disabled, or if a live inventory becomes available. Profile
  changes and same-profile reconnects invalidate it.
- There is no refresh, live endpoint call, configuration, metrics or mutation
  control in the cached route. No cache fields, storage format, contents,
  bounds, opt-in policy or permission rules were added or loosened.

Local regressions cover read-only navigation, expiry at 200% text and profile
redaction. Persisting richer offline data and physical Android network tests
are still separate P0 gaps. Task logs and credentials are never cached here.
