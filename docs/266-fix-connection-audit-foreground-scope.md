# Expire the connection Read access report on background

VirtHelm 0.1.223 hides the loaded permission report and disables scope
selection when the app leaves the foreground. Resume doesn't reload it.
Reopen **Connections → Read access** to check the active token's report again.

The inspection now also validates the foreground epoch. A late 401 from
an expired inspection cannot reject the resumed connection. A current 401
still invalidates read access. Cluster-level diagnostics still work when
inventory is denied, and node and storage scopes still need fresh visible
inventory. No endpoint, ACL or mutation behavior changed.

Local widget and held-response fixtures exercise redaction, zero automatic
inspection reads on resume, fresh reopen and stale-versus-current 401 behavior.
Physical Android, live ACL and independent security acceptance remain open.
