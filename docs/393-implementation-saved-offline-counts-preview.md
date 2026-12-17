# Preview a saved connection's offline counts

Manage connections can review the locally saved counts for one inactive
connection without switching to it. The preview needs that connection's
existing offline-counts consent and a successful cache write acknowledged
during this app run. It displays the separately dated observation, not a
live state or complete inventory. It does not join connections, retain a
selection, or show credentials or addresses.

Review and display bind to the same exact cache observation. A changed or
unavailable observation, expiry, route cover or app backgrounding cannot be
used to resume an old preview. This is a local view; it is not physical
screenshot or Recents protection. For details on local availability and
uncertain storage changes, see [offline operation](09-error-offline.md).

This addition does not change normal connection activation or request data
from a server. It does not advance guarded restore execution, restart-safe
operation holds or live acceptance.
