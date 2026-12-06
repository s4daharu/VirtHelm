# Expire cluster observations when the app leaves the foreground

VirtHelm 0.1.222 binds the Cluster, HA, Ceph and SDN read views to the
current foreground session as well as the validated connection. Loaded
observations clear on background. Resume does not reload these views;
return to Home and explicitly reopen Cluster status, then select the
desired detail. An old view cannot refresh or open another detail.
The Node Maintenance review shares the same foreground session while
retaining its current, exact-node inventory requirement.

A late response from the previous foreground session is ignored. This
includes authentication failures: a late 401 does not invalidate the
resumed session, but a 401 from a new current observation still does.

A widget fixture reproduced a previously retained quorum observation
and verifies redaction, disabled reload on resume, and a fresh explicit
reopen. A held-response fixture covers the old and current 401 paths.
The existing network-invalidation fixtures still cover all four views.

Read endpoints, permissions, stale-inventory policy and mutation gates
are unchanged. Physical Android and live PVE acceptance remain open.
