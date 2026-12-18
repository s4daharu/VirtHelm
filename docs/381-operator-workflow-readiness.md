# Operator workflow readiness

This is a source-level audit of main at `7b54228` (0.1.299), grouped
by the 13 domains in the [premium feature specification](22-premium-feature-specification.md).
“Reachable” means there is a bounded workflow in the normal app, not that
every feature in the domain is complete or that live acceptance passed.
Test fixtures and default-off demonstrations do not count.

| Domain | Source-level status | Evidence and boundary |
| --- | --- | --- |
| Cockpit | Reachable | [Home workload review](142-implementation-mobile-home-workloads.md) shows the active connection’s inventory and routes to detail/evidence. Not a cross-site dashboard. |
| Discovery | Reachable | [Global search](327-implementation-global-inventory-search.md) opens exact visible resources alongside saved local guest views and favorites. |
| Operations | Reachable | [Individual guest power](37-implementation-m1.md) and the [operation matrix](263-validation-guest-power-version-matrix.md) separate submission, UPID and observed target state. Bulk execution and crash-safe replay protection are still open. |
| VM/LXC | Reachable | [Guarded cloning](82-implementation-template-clone.md) plus bounded create, migrate and snapshot flows cover supported single-workload changes. Not rich hardware editing or unrestricted migration. |
| Console | Blocked | [Offline demos](349-validation-qemu-console-demo.md) do not provide a live guest session. Ticket/MFA, transport, Android behavior and security remain separately gated. |
| Performance | Reachable | [Guest RRD history](59-implementation-guest-rrd-history.md), comparisons and [local capacity review](114-implementation-local-capacity-review.md) show scoped bounded evidence. Not comprehensive forecasting. |
| Backup | Partial | [Restore preflight](373-fix-restore-plan-source-revalidation.md), [manual evidence](328-implementation-restore-test-reports.md) and [observed recovery points](380-implementation-recovery-reservations-and-browser-filters.md) are available. No restore execution or exact archive integrity verification. |
| Infrastructure | Reachable | [Cluster status](169-implementation-cluster-status.md) and other reviewed read-only HA, storage and network evidence. No privileged infrastructure operations. |
| Alerting | Reachable | [Incident triage](95-implementation-incident-triage.md) and opt-in bounded Android notifications/help. No remote relay or delivery guarantee. |
| Access | Reachable | [Connection management](75-connection-management-onboarding.md) and [strict TLS](228-validation-strict-tls.md) support separate API-token profiles. Ticket/MFA and app lock remain separate. |
| Native Android | Reachable | [Notification deep links](101-implementation-notification-incident-deep-link.md), optional offline inventory and the [health widget](323-implementation-android-health-widget.md) are in the app. Current-device acceptance is still separate. |
| Insights | Partial | [Task log evidence](274-fix-task-log-page-evidence.md) supports inspection. A coherent local explanation joining cause, evidence, unknowns and the next check is not complete. |
| Ecosystem | Partial | A [read-only, session-only PBS browser](180-implementation-pbs-browser-preview.md) is available. Durable PBS profiles, PDM and a scoped multi-site summary remain separate. |

Post-audit refinement: [local PBS address presets](pbs-endpoint-presets.md)
remove repeated address entry while preserving manual PBS credentials and
session-only browsing. This does not complete durable PBS profiles or
change the Ecosystem assessment.

The [observed backup task follow-up](observed-backup-task-followup.md) adds
a bounded current worker review without new requests on entry. It does not
identify specific scheduled job runs, verify archives, or establish recovery,
so Backup and Insights remain partial.

The [sanitized task handoff](396-implementation-sanitized-task-handoff.md)
adds a local preview and explicit copy for the current task and log page,
not cross-task causal correlation. [PBS sync job status](pbs-sync-job-status.md)
adds permission-filtered push/pull observations for one selected datastore;
it does not establish replication completeness, integrity, or restore readiness.
Neither changes the 9 reachable / 3 partial / 1 blocked audit.

The [maintenance destination worksheet](397-implementation-maintenance-destination-worksheet.md)
groups current visible workload follow-ups without scheduling or assessing
placement. [PBS datastore storage metrics](pbs-datastore-storage-metrics.md)
add a scoped filesystem observation and, when reported, separate S3 activity
counters. Neither changes the readiness counts or acceptance gates.

[Reported PBS snapshot contents](398-implementation-pbs-reported-contents.md)
summarize the selected snapshot's already-loaded archive list locally.
[Replication configuration](399-implementation-replication-configuration.md)
shows visible configured PVE jobs, not runtime replication status. These
are scoped observations; neither changes the readiness counts or gates.

[PBS filesystem usage history](400-implementation-pbs-filesystem-usage-history.md)
reports historical local filesystem observations, not exclusive datastore or
bucket usage. [Node maintenance replication dependencies](401-implementation-node-replication-dependencies.md)
relate visible replication configuration to the current inventory without
running jobs or verifying replicas. Neither changes readiness or acceptance.

[Local incident evidence](403-implementation-local-incident-evidence.md)
helps find reported backup snapshots around an incident and compare completed
workers on one node. These bounded observations do not complete Backup or
Insights and do not change any production acceptance gate.

## Implementation handoff

Nine domains have bounded reachable paths, three are partial, and one is
blocked. This is a floor, not a percentage of completed features. Track
progress against concrete operator outcomes: improve practical recovery
handoff and guarded operations before a broad visual overhaul. The transition
requires both broad coverage (at least eight independently evidenced
reachable domains) and the core safety loops: a reachable, guarded same-node
restore to an alternate VMID, with exact source and target, once-only
submission, task outcome and independent target verification; and durable,
restart-safe handling of uncertain high-impact actions before relying on or
enabling those actions. A dormant coordinator, handoff or synthetic rehearsal
does not satisfy these conditions by itself.

Do not equate this ledger with production readiness. The
[release acceptance handoff](278-release-acceptance-handoff.md) still separates
real PVE 8.4/9.2 and PBS 4.2 validation, exact signed Android verification,
and independent security review. A blocker to those checks is not a reason
to stop implementing and testing independently feasible local work.
