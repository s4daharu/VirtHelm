# Review a saved site and compare reported packages on two nodes

- **Settings → Connections → select a named site → Site overview** lists the
  site's individual saved connections. Choose **Show saved counts** on one row
  to reveal only an eligible, consented, same-session observation and its own
  UTC timestamp. An unconfirmed consent change or an unavailable observation
  does not substitute fresh network data. No site totals, cluster identity or
  health assessment are inferred. See [saved observations by site](connection-site-overview.md).
- **Node → Inspect → Package versions → Compare with another node** lets an
  operator choose one online peer and explicitly read its reported installed
  packages. Compare literal version strings in the two separately dated,
  permission-scoped lists; an item reported in just one list is not proven
  absent from the other host. Running kernel and manager are shown separately.
  The result does not establish version ordering, compatibility, reboot
  readiness, or available updates. See [two-node package comparison](node-package-comparison.md).

Neither workflow changes server state. No credential read or activation is
needed to open the local site overview. Package comparison adds no endpoint,
background scan, installation, or live-server or physical-device acceptance.
