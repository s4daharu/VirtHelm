# Premium Implementation Roadmap — Epics, Dependencies and Exit Criteria
This supersedes priority breadth in [11-roadmap-backlog.md](11-roadmap-backlog.md) while retaining secure MVP prerequisites. **No guaranteed dates** without team velocity, hardware and a live test lab.

## Milestone sequence
| Release train | Epic | Dependency | Ship gate |
|---|---|---|---|
| M0 Research/security baseline | verify PVE 8.4/9.2 contracts, TLS trust, versions, secure storage, architecture/CI | disposable PVE cluster, Android devices | all F0 critical unknowns resolved |
| M1 Foundations | Flutter shell, design tokens, profiles, API token, origin-bound HTTP, cache lifecycle | M0 | authenticated read fixtures and security tests |
| M2 Premium read cockpit | multi-profile dashboard, guests/nodes/storage/tasks, charts, search, favorites, notification center | M1 | no false status, accessibility and 200-guest performance |
| M3 Safe operator | power controls, task orchestration, RRD, backup status, snapshot read, alert foreground | M2 | 8.4 + 9.2 mutating-test evidence |
| M4 Premium operations | ticket/MFA, console if RFC passed, snapshot/backup execution, wizard-based creation/clone/migration | M3 | 2FA, console WebSocket, data-loss/retry tests |
| M5 Infrastructure pro | HA/Ceph/SDN/storage/firewall read -> targeted edits, maintenance planner, role views | M4 + multi-node lab | quorum, rollback/recovery runbooks reviewed |
| M6 Intelligence + ecosystem | local prediction, incident correlation, optional PBS/PDM/relay, native widgets | prior modules as appropriate | separate service compatibility and privacy gates |

Deliver feature flags continuously; use alpha/beta stages and promote individual epics only after evidence rather than waiting for every M6 idea.

## WBS with story IDs, sizes are placeholders
**EP-SEC (M0/M1):** SEC-01 TLS origin guard and certificate trust; SEC-02 Keystore and backup exclusions; SEC-03 token/cookie strategy; SEC-04 secrets redaction and [connection input privacy](212-implementation-connection-input-privacy.md) and [saved task incident privacy](220-fix-saved-task-incident-privacy.md); SEC-05 app-lock/biometric (the [screen-protection and device unlock diagnostic](181-implementation-local-security-foundation.md) are implemented; automatic locking awaits device and recovery validation); SEC-06 abuse/pen test.
**EP-CORE (M1/M2):** CORE-01 profile wizard; CORE-02 permission/capability discovery ([current guest Access reports](209-fix-guest-permission-freshness.md)); CORE-03 session generation; CORE-04 caching/offline state (counts-only cache plus AND-011 separately opted-in 24-hour display-only stale node/guest identity list implemented; persistent detail/metrics/config/task caching remains gated); CORE-05 network retry/timeouts and [foreground refresh recovery](217-fix-resume-refresh-followup.md); CORE-06 observability.
**EP-UX (M1–M3):** UX-01 design kit; UX-02 dashboard; UX-03 explore/search ([large guest inventory implementation and synthetic acceptance](126-implementation-large-guest-inventory.md); physical AC-15 remains open); UX-04 guest details; UX-05 task timeline ([local status and actor filtering](127-implementation-task-actor-filters.md), [start time windows](319-implementation-task-start-time-filter.md), [exact operation filtering](320-implementation-task-operation-filter.md), and [summary state shortcuts](321-implementation-task-summary-state-shortcuts.md)); UX-06 graphs; UX-07 accessibility/strings; UX-08 native system integrations ([explicit guest IP copy](193-implementation-copy-guest-ip.md) implemented; [the Android health widget](323-implementation-android-health-widget.md) has an opt-in source implementation).
**EP-GUEST (M3/M4):** GUEST-01 power/task lifecycle; GUEST-02 snapshots (bounded inventory/create/stopped-only non-RAM rollback/delete and [read-only ancestry](167-implementation-snapshot-ancestry.md) implemented; RAM-state/running rollback, description editing, automatic retention and mutation-aware branch operations remain gated); GUEST-03 backup action (bounded one-off start, exact-guest archive visibility, evidence-limited validation confidence, and GET-only same-node alternate-VMID restore planning/conflict preflight implemented; PBS-backed integrity verification and restore execution remain gated); GUEST-04 config read ([current-scope configuration browsing](208-fix-guest-configuration-freshness.md) and [read-only QEMU filesystem observations](214-implementation-guest-filesystems.md)); GUEST-05 create/clone; GUEST-06 migration; GUEST-07 deletion safe flow; GUEST-08 console RFC.
**EP-INFRA (M5):** INF-01 node/cluster (bounded [read-only quorum and membership](169-implementation-cluster-status.md), [read-only node services](185-implementation-node-services.md) with bounded whole-list conflict checking, [reported certificate dates](186-implementation-node-certificates.md), [installed package versions](189-implementation-node-versions.md) with bounded whole-list conflict checking, and [node clock readings](204-implementation-node-clock.md) implemented; service controls and mutation gates unchanged); INF-02 HA/dynamic load balancing (bounded [read-only HA manager and guest status](170-implementation-ha-status.md) implemented; configuration, failover simulation, rebalancing and maintenance edits remain gated); INF-03 Ceph (bounded [read-only Ceph health, raw capacity and object counts](171-implementation-ceph-status.md) implemented; [optional read-only pool and OSD lists](184-implementation-ceph-detail.md) implemented; full topology, remediation and mutation gates unchanged); INF-04 SDN/firewall (bounded [read-only running zones and VNets](172-implementation-sdn-inventory.md) and [read-only pending change review](173-implementation-sdn-pending.md) implemented; [read-only node interfaces](188-implementation-node-interfaces.md) implemented; [read-only node firewall settings](198-implementation-node-firewall.md), [datacenter options](199-implementation-datacenter-firewall.md) and [guest options](200-implementation-guest-firewall.md) implemented; rule inventory and all edits remain gated); INF-05 storage/ZFS (bounded [read-only node ZFS pools](174-implementation-zfs-pools.md) implemented; [read-only node disk inventory](187-implementation-node-disks.md) [storage installer media](191-implementation-storage-installer-media.md) and [guest volumes](194-implementation-storage-guest-volumes.md) implemented; device topology, SMART probes, scrub and storage mutations remain gated); INF-06 maintenance planner (bounded [read-only node review](175-implementation-node-maintenance-review.md) implemented; evacuation, scheduling, execution and recovery remain gated); INF-07 audit/task correlation (bounded [exact task identity across session and recent server history](176-implementation-task-audit-correlation.md) implemented; durable audit records and causal incident attribution remain gated).
**EP-ALERT (M3/M6):** ALERT-01 [foreground rules with current evidence](216-fix-foreground-alert-evidence.md) and [valid resource samples](218-fix-foreground-threshold-samples.md); ALERT-02 session-local acknowledgement, bounded earlier-signal timeline, mobile search/source filters, guarded batch review and bounded profile-scoped durable occurrence history implemented; catalog ALERT-007 foreground notification quiet hours/cooldown implemented with generic opt-in foreground-only Android delivery; ALERT-03/ALERT-009 first Android WorkManager node-state slice implemented with opt-in >=15-minute inexact checks, Keystore-encrypted worker credentials and coverage evidence; ALERT-010 device-wide secure-lock-screen privacy implemented with hidden-by-default or generic-only delivery; AND-010 generic notification deep link to the unlocked Incidents destination implemented without resource identifiers; shared per-profile native foreground/scheduled delivery deduplication implemented in 0.1.57; bounded opt-in background failed-task parity implemented in 0.1.58; bounded opt-in scheduled node-CPU threshold parity implemented in 0.1.59; bounded opt-in scheduled guest-CPU threshold parity implemented in 0.1.61; bounded opt-in scheduled storage-usage threshold parity implemented in 0.1.62; [scheduled threshold sample validity](219-fix-scheduled-threshold-samples.md) excludes unavailable resources and duplicate VMIDs; [scheduled alert confirmation](226-fix-scheduled-threshold-confirmation.md) caps pending counts and restarts after a backward clock step; bounded exact foreground/scheduled incident correlation implemented in 0.1.63 with profile-scoped hashes and timestamp-only durable attribution; bounded opaque exact-current foreground notification focus implemented in 0.1.64; bounded exact scheduled notification focus implemented in 0.1.65 while direct automatic resource-page navigation remains gated; bounded 0–60-minute wall-clock threshold duration windows implemented for foreground and opted-in scheduled rules in 0.1.66; bounded same-node current incident context across node/task/rule sources implemented in 0.1.67 without persistence or causality claims; bounded operator-started 1–24-hour notification-only maintenance silence implemented in 0.1.68 across foreground and scheduled Android delivery without stopping incident detection or scheduled reads; richer historical/causal cross-resource timelines and automatic/server-derived maintenance calendars remain gated; ALERT-04 optional relay RFC; ALERT-05 bounded local snapshot capacity review of node/guest RAM and per-node storage implemented in 0.1.69; bounded retrospective per-storage RRD capacity comparison implemented in 0.1.70; bounded conditional per-storage linear runway scenarios implemented in 0.1.71; bounded two-node historical CPU/memory comparison implemented in 0.1.72; bounded same-node same-kind guest historical CPU/memory comparison implemented in 0.1.73; statistical/seasonal forecasts, allocation-aware headroom, bounded cross-node same-kind guest historical comparison implemented in 0.1.75; mixed-kind/cross-profile guest comparisons and broader evidence-backed insights remain gated.
**EP-ECO (M6):** ECO-01 PBS auth/adapter and ECO-02 PBS backup explorer ([session-only read-only preview](180-implementation-pbs-browser-preview.md) implemented; live acceptance and saved profiles remain gated); ECO-03 PDM auth/adapter; ECO-04 unified multi-site view; ECO-05 permissions/isolation verification.
**EP-REL (every train):** REL-01 toolchain pin and [Flutter source dependency inventory](207-validation-flutter-dependency-inventory.md) and [exact APK executable inventory](210-validation-apk-component-inventory.md) implemented; packaged native ELF ABI header validation and [Android version marker comparison](284-validation-android-version-markers.md) implemented; full APK SBOM remains open; REL-02 unit/contract/integration tests; REL-03 signed staging builds; REL-04 security review; REL-05 release note and rollback plan.

## ProxMobo feature comparison and next slices
The [Android comparison and acceptance plan](177-plan-proxmobo-feature-parity.md)
maps current coverage and orders the next gaps. [On-demand QEMU guest IP
readings](178-implementation-qemu-guest-network.md) and [LXC runtime IP
readings](179-implementation-lxc-guest-network.md) now have bounded previews.
The [isolated read-only PBS browser](180-implementation-pbs-browser-preview.md)
has a session-only preview. The [Android home-screen summary](323-implementation-android-health-widget.md)
and a gated [app-lock preview](322-implementation-android-app-lock-preview.md) have
source implementations. Guest console remains gated. [Chart point inspection](182-implementation-history-point-inspection.md) now plots [observations by elapsed time](192-implementation-elapsed-history.md). [Read-only guest notes](183-implementation-guest-notes.md) are implemented in source; [Read-only Ceph pool/OSD detail](184-implementation-ceph-detail.md) now has a bounded preview.
Compare the first slice against shipped PVE versions before requesting broader
permissions. The proposed slices do not waive the release gates below.

## Open acceptance after the 0.1.230 scope review

Status here refers to the app source, not to a production certification.

| Area | Status | What remains |
| --- | --- | --- |
| Session-scoped guest/cluster/storage browsing, [node workloads](196-implementation-node-workloads.md), graph inspection, guest notes and [guest OS](222-implementation-guest-os.md) | Implemented in source | Physical large-text/TalkBack, real 8.4/9.2 field and restricted-ACL evidence, and device performance using the [200-guest benchmark](195-implementation-guest-benchmark.md). |
| Guest power | Partial | Individual guarded actions with [socket-free QEMU/LXC AC-04/05/06 checks](263-validation-guest-power-version-matrix.md) and [local per-target review](197-implementation-guest-power-review.md), with [blockers first](223-fix-guest-power-review-findings.md) and optional [GET-only permission/status checks](330-implementation-guest-power-checks.md); live authorization and batch execution and reconciliation remain gated (AC-07). |
| Provisioning, snapshots, migration and backups | Partial | Bounded reviewed flows exist; restore execution, broader destination/migration coverage, RAM-state rollback and destructive live validation remain gated. |
| Infrastructure visibility | Partial | Read-only Ceph pool/OSD summaries, node services, reported certificate dates, disk inventory, node interfaces, reported node and datacenter firewall options, installed package versions, and node clock readings are implemented under [Node → Inspect](190-implementation-node-inspect-workspace.md). Guest firewall options are in Guest → Configuration; live field and ACL acceptance remains open. Repair, placement, maintenance execution, HA/SDN edits and host controls are not enabled. |
| PBS and cross-site | Partial / not started | Session-only PBS preview exists; [Back cancels pending reads](205-fix-pbs-pending-navigation.md) and [loaded results can be filtered locally](211-implementation-pbs-local-filter.md), with [parent filters retained on Back](221-implementation-pbs-parent-browse-position.md). [Verification reports](215-implementation-pbs-verification-report.md) and [snapshot sizes](225-implementation-pbs-snapshot-size.md) are display-only, not evidence of a tested restore. [Ambiguous group counts](230-fix-pbs-duplicate-group-counts.md) are omitted without losing navigation. Saved trusted PBS profiles and live ACL checks remain open. [Synthetic PVE/PBS isolation](206-validation-cross-service-isolation.md) covers part of AC-14. PDM and unified view are not started. |
| Android app lock and widget | Partial | [App lock preview](322-implementation-android-app-lock-preview.md) holds new enrollment behind the preview build flag and still needs physical and independent security acceptance. [Widget](323-implementation-android-health-widget.md) shares only opted-in, last-observed counts and still needs physical launcher acceptance. |
| Console and ticket/MFA | Gated | Separate live PVE, security, credential lifecycle and physical accessibility evidence before enabling. |
| Release promotion | Blocked on acceptance | Signed prereleases are not stable certification. Apply the live dual-version, Android accessibility, fault and independent review gates in [33](33-test-acceptance-release-gates.md). |

[Packaged Android privacy flags](237-validation-compiled-apk-policy.md)
can now be checked in exact signed artifacts without installing them.
[The release job](238-validation-release-policy-gate.md) now requires those checks on both splits. [Native scheduled fixtures](247-validation-native-scheduled-ci.md) now gate Android CI, and [manual releases](248-validation-manual-release-checks.md) run those fixtures and the guest benchmark checks before signing. Physical runtime acceptance is separate.

[Scheduled check timing](268-fix-scheduled-check-timing-copy.md) is explained before opt-in; physical WorkManager acceptance remains open.

[Backup job gap drill-down](289-implementation-backup-gap-archive-drilldown.md) opens read-only archive evidence for an exact current guest without treating job membership as backup status.
[Backup inclusion drill-down](290-implementation-backup-inclusion-archive-drilldown.md) makes the same archive check available for an exact guest in a complete individual job report.
[Backup reporting](229-fix-ambiguous-backup-report-identities.md) now
omits conflicting job and guest identities even when one duplicate is
malformed. The views remain read-only, bounded configuration evidence. [Schedule reports](258-fix-backup-schedule-foreground-scope.md) expire when the app leaves the foreground. [Archive identity](249-fix-backup-archive-identity.md) excludes duplicated backup volumes and refuses to confirm a restore source from a truncated list. [Archive read scope](250-fix-backup-archive-read-session.md) clears backup evidence and expires open restore reviews after access loss.

[Restore preflight evidence](269-fix-restore-preflight-evidence-copy.md) distinguishes archive visibility and storage checks from a tested restore, including when preflight completes.

[Backup foreground read scope](270-fix-backup-foreground-read-scope.md) clears archive and restore preflight evidence after backgrounding, and ignores obsolete authentication failures.

[Backup comparison](271-fix-backup-comparison-storage-freshness.md) uses only storage rows from the current inventory refresh, including usable partial responses.

[Incomplete archive evidence](272-fix-backup-incomplete-evidence.md) is distinguished from a successful empty read.
[Backup reporting scan coverage](311-fix-backup-report-scan-coverage.md) excludes disputed or oversized configuration evidence before showing job and guest summaries.
[Recovery inventory scan coverage](312-fix-recovery-inventory-scan-coverage.md) withholds disputed archives and snapshots without relaxing recovery review gates.
[Guest filesystem identity coverage](313-fix-guest-filesystem-identity-coverage.md) withholds conflicting and oversized mount observations while preserving the explicit read scope.

[Archive refresh evidence](273-fix-backup-refresh-evidence.md) clears the previous list and confidence while a new read is pending.

[Task log page evidence](274-fix-task-log-page-evidence.md) keeps conflicting or wrong-page lines out of Task Details and distinguishes incomplete from empty. Live task-log ACL and device checks remain open.
[Task details foreground scope](275-fix-task-log-foreground-scope.md) clears open log pages and discards outstanding reads when the app leaves foreground.
[Storage content identity limits](276-fix-storage-content-identity-limit.md) detect conflicts beyond the displayed rows and distinguish oversized lists from empty.
[Local storage name filters](287-implementation-storage-content-filter.md) help find an installer or volume in the loaded list without a server request.
[Storage history current overview](277-fix-storage-history-current-overview.md) prevents retained storage from opening history after overview access is lost.
[Release acceptance handoff](278-release-acceptance-handoff.md) lists manual Android, dual-version PVE and separate PBS 4.2 read-only lab cases with an evidence template. It records no completed gates. [Prerelease candidate identity](314-validation-prerelease-identity.md)
now checks the remote tag before publication and can tie private handoff
records to a trusted Git tag and the matching Android split build.

[Synthetic migration lifecycle](298-validation-migration-wire-acceptance.md) checks the existing guarded source/destination, single submission and inventory reconciliation; live write acceptance remains separate.
[Backup storage preflight identity](299-fix-backup-preflight-storage-identity.md) rejects duplicated or wrong-node pools without discarding independent valid pools.
[LXC discovery identity](300-fix-lxc-discovery-identity.md) withholds ambiguous pools and template volumes; incomplete discovery cannot authorize creation.
[Synthetic backup lifecycle](301-validation-backup-wire-acceptance.md) checks exact reads, one submission, task reconciliation and no replay. Live backup and recovery gates remain open.
[Clone task identity](302-fix-clone-task-identity.md) tracks only the exact source-scoped worker and checks reservation reconciliation with a synthetic gateway.
[Synthetic stopped-guest removal](303-validation-guest-removal-wire-acceptance.md) checks exact preflight, one request, task reconciliation and no replay. Live destructive acceptance remains separate.
[Synthetic provisioning create lifecycle](304-validation-provisioning-create-wire.md) checks exact discovery, permissions, one request, task reconciliation and no replay. No live provisioning was performed.

[Guest snapshot scope](251-fix-guest-snapshot-read-scope.md) keeps listings, ancestry and reviews tied to current guest evidence.
[Snapshot identity coverage](252-fix-snapshot-inventory-identities.md) omits ambiguous names and keeps incomplete lists read-only.
[Local snapshot confirmation checks](267-validation-snapshot-confirmation.md) cover the named snapshot, loss warning and expired-review behavior for both guest kinds.

[Maintenance membership evidence](253-fix-maintenance-membership-evidence.md) omits contradictory node identities without changing mutation or quorum policy. [HA status](259-fix-ha-status-identity-conflicts.md) also withholds conflicting manager, fencing and service records. [Ceph inventory](260-fix-ceph-inventory-identity-conflicts.md) withholds disputed pool and OSD readings.
[Maintenance reviews](296-fix-maintenance-review-inventory-scope.md) retire old quorum and HA evidence when its workload inventory is refreshed.

[Scheduled node evidence](254-fix-scheduled-node-evidence.md) prevents malformed or duplicate node samples from replacing an earlier observation.
[Authentication loss](261-fix-auth-loss-publish-before-cache-cleanup.md) invalidates open observations before waiting for cache erasure.
[Scheduled settings scope](255-fix-scheduled-settings-configuration-scope.md) prevents a stale policy from being reused after token replacement.
[Scheduled guest CPU identity checks](256-fix-scheduled-guest-cpu-identity.md)
reject malformed inventory without clearing prior CPU incidents.
[Scheduled partial read failures](257-fix-scheduled-partial-read-failures.md)
keep independent evidence without reporting a complete run.

[Storage inventory](245-fix-storage-inventory-identity.md) now reports partial coverage when a pool ID is ambiguous or attributed to another node. [Scheduled storage thresholds](246-fix-scheduled-storage-identity.md) also refuse misattributed, coerced or whitespace-aliased IDs.

A [strict TLS loopback fixture](228-validation-strict-tls.md) isolates
hostname and trust checks for AC-01. It does not close physical Android
or independent security acceptance.

A [socket-free inventory acceptance suite](201-validation-synthetic-inventory-acceptance.md) advances AC-02/03 with both version labels, but is not live ACL or compatibility evidence.

[Capacity review](235-fix-capacity-source-coverage.md) keeps current
memory observations when storage cannot be assessed, without using old
storage data or inferring health. [Tap a reading](236-implementation-capacity-drilldown.md) to open the exact currently observed resource.

[Scheduled failed-task checks](234-fix-scheduled-task-identities.md)
keep prior evidence without advancing the watermark on ambiguous input.
[Completion evidence](239-fix-scheduled-task-completion-evidence.md) also
rejects unknown results and future completion times. [Conflicting task results](240-fix-conflicting-task-results.md) no longer imply success or failure in either foreground or scheduled checks.

[Foreground alert wire acceptance](288-validation-foreground-alert-wire.md) verifies incomplete and recovered read evidence without a running PVE server.
[Incident review confirmations](292-fix-incident-review-occurrence.md) apply only to a continuously observed signal in the same active review session.
[Notification focus](293-fix-incident-notification-focus-scope.md) is discarded when its original active session or matched occurrence is replaced.
[Incident detail links](295-fix-incident-detail-entry.md) recheck the current foreground occurrence and exact resource before opening.
[Node workload links](297-fix-node-workload-entry-scope.md) reject taps from replaced inventory or access sessions.
[Foreground confirmation](233-fix-foreground-threshold-clock.md)
restarts its pending window after a backward clock step, matching the
scheduled rule behavior without changing alert delivery.

[Task detail entry](285-fix-task-detail-entry-session.md) keeps opening a task tied to the row and read session that displayed it.
[Socket-free mixed-ACL detail acceptance](286-validation-mixed-acl-details.md) checks exact guest permissions, storage content and task logs over the production read pipeline. Live restricted ACL acceptance remains open.

[Performance history](283-fix-history-foreground-scope.md) also expires on background for guest, node and storage charts. Resume never reloads history automatically.

[Task details](231-fix-task-inspection-session.md) now clear loaded logs
and discard pending status/log responses after loss of the read session.
[Storage history](241-fix-storage-history-read-session.md) now also clears the chart and data table and requires a new explicit read after recovery. [Node performance history](242-fix-node-history-read-session.md) likewise clears the chart, data table, and peer comparison when read access ends. [Guest performance history](243-fix-guest-history-read-session.md) protects both the primary guest and same- or cross-node peer reads.

[Recent task identity](232-fix-task-history-row-identity.md) excludes
ambiguous or wrong-node rows before incident and backup evidence uses them. [Local task limits](244-fix-recent-task-coverage-limit.md) now report known omissions as incomplete coverage.
[Recent-task scan coverage](310-fix-recent-task-scan-coverage.md) excludes conflicting or oversized node results before Tasks, backup or incident evidence uses them.

[Recent-task freshness](202-fix-recent-task-history-freshness.md) is explicitly guarded across network and authentication changes; live recovery acceptance is unchanged.

The 200-guest benchmark now has [per-run frame summaries](203-validation-guest-frame-reports.md). No physical performance result has been recorded.

[Rejected offline snapshots](262-fix-auth-loss-queued-cache-read-guard.md) stay hidden during same-profile reselection while erasure is queued.
[ZFS pool readings](264-fix-zfs-foreground-observation-scope.md) expire with the foreground node observation and require reopening after resume.
[Cluster, HA, Ceph and SDN readings](265-fix-cluster-foreground-observation-scope.md) also expire on background; resume does not reopen them.
[Connection Read access reports](266-fix-connection-audit-foreground-scope.md) also clear when the app backgrounds and require a fresh explicit check.

## Dependencies and critical path
SEC-01 -> CORE-01/05 -> CORE-02/03 -> UX-02/03/04 -> GUEST-01 -> REL staging. Ticket/MFA -> console; backup read -> backup execution -> restore; guest config read -> create/clone -> migrate; network/quorum observation -> HA/SDN changes; PDM/PBS adapter versions -> cross-site operations; relay auth/infrastructure -> remote push alerts.

## Delivery policies
- One story = feature + acceptance + contract evidence + security/ACL mapping + test fixture + UX states + documentation.
- “Progress” cannot be claimed by number of unverified API endpoints.
- PR approval mandatory for R2+ operations; independent reviewer for R3/R4 infrastructure/restore.
- Develop on feature branches; no direct production cluster testing of destructive or unproven workflows.
- Promotion must pass documented checklists in [33-test-acceptance-release-gates.md](33-test-acceptance-release-gates.md).

## Milestone definition of done
At each release: exact source versions, app commit and Android package identity pinned; CI passes; supported-version matrix tested; secrets/TLS no failures; UX/accessibility signoff; risk register updated; evidence stored without live secrets; release notes identify unsupported features honestly.
