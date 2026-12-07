# Keep maintenance evidence together

VirtHelm 0.1.258 ties a node’s read-only Maintenance review to the
exact node, foreground connection and clean inventory observation that
opened it. When the inventory refreshes, the open review expires even
if the node is still visible. This prevents new workload totals from
appearing alongside quorum and HA results requested for an older review.

An expired review clears earlier readings and ignores pending replies.
Return to the node and reopen the review when inventory is ready. While
the original observation remains current, Reload reads fresh cluster
and HA results independently; a slow or denied source does not hide the
other. Workload counts still describe visible guests only, not evacuation.

Local controller and widget tests cover a successful refresh during a
pending read, scope invalidation, clean reopening eligibility, and
updated workload counts without extra reads. No new requests, privileges,
maintenance controls, readiness verdict or live-server claims are added.
