# Withhold disputed cluster and HA evidence

A conflicting record outside the display window could previously leave
a quorum, membership or HA row visible. Cluster status now checks
claims throughout the response up to 1,024 rows while still projecting
only the first 256. Malformed records can dispute both the cluster and
node identities they claim. A disputed quorum does not retain the
configured membership count. Previously suppressed responding-node
labels remain suppressed when the display window is incomplete.

HA similarly checks claims through row 1,024 while projecting only
the first 512. A response above the scan limit withholds all projected
status and is labeled too large to verify, not empty. Maintenance
review uses the same evidence and keeps its independently scoped
workload readings separate. No request, permission, mutation gate or
persistence changes.

Synthetic cases cover late conflicting records, exact scan limits,
partial independent results and oversized responses. Large-text
cluster and HA routes distinguish oversized results from empty data;
the maintenance review tests also exercise disputed tail rows.
Live PVE 8.4/9.2 ACL, HA and physical Android acceptance remain open.
