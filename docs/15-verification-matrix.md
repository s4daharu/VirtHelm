# Claim-to-Source and Release Verification Matrix

Evidence status codes: **DOC** = official source substantiates the concept; **AUTO** = implemented behavior covered by automated source/unit/contract/build checks; **PLAN** = chosen design; **PENDING** = real integration/security/device evidence still required; **PASS** is reserved for attached target-environment evidence.

**2026-11-11 bounded live evidence:** one PVE 9.2.26 server passed GET-only HTTP/schema inspection and 23 adapter-enforced GETs through the actual gateway/parsers. See [audit 93](93-whole-repository-cross-check-2026-11-11.md) for exact scope and limits. This is not a blanket PASS for the rows below: PVE 8.4, mutations, restricted-token ACLs, backend variants and physical-device gates remain open.

| Claim / behavior | Current evidence | Remaining evidence |
|---|---|---|
| PVE HTTPS/API-token protocol and token-console limitation | DOC + AUTO header/transport tests | PVE 8.4/9.2 auth/ACL lab |
| Active token audit grants on an exact cluster, node or storage path | DOC [self-permissions GET](https://github.com/proxmox/pve-access-control/blob/7596eb2310938e19cb64b61e1d0544f5eaeab264/src/PVE/API2/AccessControl.pm) + synthetic request, unknown-state, ACL and route-isolation tests | Live PVE 8.4/9.2 read-only ACL fixtures and physical Android accessibility |
| Exact-guest effective permission hints via `/access/permissions?path=/vms/{vmid}` | DOC upstream access-control contract + AUTO parser/gateway/controller/widget tests | sanitized PVE 8.4/9.2 token privilege-separation/ACL fixtures and physical Android accessibility/network lifecycle |
| HTTPS-only origin, redirect rejection, explicit TLS failure | AUTO, including [independent trust and hostname loopback checks](228-validation-strict-tls.md) | physical-device valid/wrong-name/expired/private-CA tests |
| Profile credential isolation and secure-storage metadata separation | AUTO | Android Keystore backup/restore/device-loss tests |
| Guest detail/confirmation redaction on profile switch and same-profile reconnect | AUTO widget regression and generation guards | physical Android route/dialog race and screen privacy testing |
| Inventory expiry relabels last-observed data without network I/O; open power and deletion confirmations block stale evidence | AUTO widget regressions; the expiry and power-dialog presentation were checked on Android 17 at maximum text with synthetic data | signed-build device recheck, spoken TalkBack, physical deletion-dialog/keyboard pass, live network recovery and disposable guest mutation matrix |
| Guest detail tabbed layout and persistent bottom action bar | AUTO widget tests + 320dp/200% text regression | physical Android TalkBack, touch-target and dialog-at-scale review |
| Node and storage detail tabbed layouts with explicit history tabs | AUTO widget tests + analyzer | physical Android TalkBack, touch-target and 360/393/412dp review |
| Guest filter bottom sheet, compact controls and searchable large node/tag/pool pickers | AUTO 200-guest, 320dp/200%-text widget regression and 5,000-guest model regression; [scope](126-implementation-large-guest-inventory.md) | physical Android TalkBack, touch targets and 200-guest frame-timing evidence (AC-15) |
| Recent-task summary, lazy rows and local actor/node/state filters scoped to loaded records | AUTO model and 200-task, 320dp/200%-text widget regression; [scope](127-implementation-task-actor-filters.md) | real PVE 8.4/9.2 task-attribution and restricted-ACL fixtures; physical Android TalkBack and frame timing |
| [Recent server task refresh](202-fix-recent-task-history-freshness.md) rejects obsolete results after network or authentication loss and keeps a freshness warning | AUTO socket-free gateway/controller tests for late response and subsequent recovery | Physical Android network transitions; real PVE ACL and session-lifecycle checks |
| Full-screen threshold-rule editor with searchable grouped targets and rule editing | AUTO widget tests + analyzer | physical Android TalkBack, large-text editor layout and 360/393/412dp review |
| Pre-merge UI/repository cross-check | AUTO analyzer/tests/source/docs/delivery checks + generated-runner hardening | pinned-toolchain CI debug build; physical Android and live PVE gates remain open |
| [Watch Brief presentation pilot](402-implementation-watch-brief-pilot.md) | AUTO synthetic Home, Incidents and Task details tests for theme isolation, large text, queue coverage and retained navigation/inspection behavior | Signed-build Android accessibility and live deployment acceptance unchanged; no new operation or network behavior |
| Bounded local Home capacity review from fresh complete node/guest RAM and per-node storage measurements, with 85% high-usage heuristic, missing-data handling, five-card cap and no aggregation/persistence/action | AUTO synthetic pure/widget tests and source guards; pinned source-head CI run 44559806966 and docs check 44559807523 passed; final verification-record check pending | PVE 8.4/9.2 storage/ACL fixtures, physical Android large-text/accessibility and 200-guest performance evidence; not a forecast or release PASS |
| [Visible replication configuration](399-implementation-replication-configuration.md), single intentional `GET /cluster/replication` | DOC pinned manager 8.4.1/9.2.0 guest-scoped configuration reader; AUTO synthetic schema/HTTP, scoped mobile route and invalidation checks | Live token/ACL, deployment and physical accessibility unverified; no replication health or recovery proof |
| [Node maintenance replication dependencies](401-implementation-node-replication-dependencies.md) | DOC existing PVE configuration reader; AUTO synthetic exact visible node/guest, direction grouping, denial, late results and large text | Live PVE ACL and physical Android unverified; no replication health or safe-maintenance claim |
| [Selected PBS datastore filesystem usage history](400-implementation-pbs-filesystem-usage-history.md) | DOC pinned PBS 4.2.8-1 datastore RRD GET; AUTO synthetic authorization, shifted-series timestamps, unavailable observations, stale reload and large text | Live PBS ACL and physical Android unverified; no exclusive datastore usage, bucket capacity or forecast claim |
| Read-only cluster backup schedule directory via `GET /cluster/backup`; bounded metadata, separate denied/empty/partial states, no job actions or coverage claims | DOC [upstream backup schedule GET](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Backup.pm) + synthetic parser, gateway, and 320dp/200% widget tests | PVE 8.4/9.2 schema and root `Sys.Audit` ACL fixtures, physical Android TalkBack |
| On-demand per-job guest and volume inclusion via `GET /cluster/backup/{id}/included_volumes` | DOC [upstream inclusion GET](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Backup.pm) + synthetic allowlist, ACL, and route-isolation regressions | PVE 8.4/9.2 live ACL fixtures and physical Android TalkBack |
| Latest visible exact-guest backup comparison across bounded eligible storage reads | AUTO synthetic controller and 320dp/200%-text widget tests; reuses the [existing archive contract](90-implementation-guest-backup-archive-read.md) | Live PVE 8.4/9.2 storage/ACL fixtures and physical Android accessibility; archive visibility is not verification |
| [Observed backup worker follow-up](observed-backup-task-followup.md) compares dated worker outcomes in only one already current Tasks observation; no schedule-to-worker association | DOC pinned 8.4/9.2 scheduler and worker source + AUTO identity, chronology/coverage, route/expiry and large-text fixtures | No archive, scheduled job success, restore, live version/ACL or physical Android proof |
| [Guided backup worker investigation](backup-investigation-case.md): uses accepted history; one optional exact-worker status read and one bounded first log page only after confirming identity, with no automatic retries | DOC [pinned task GET contracts](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Tasks.pm#L1830-L2200) + AUTO synthetic response-identity, transient transport, large-text and scope-loss tests; legacy task viewer unchanged | Live PVE 8.4/9.2 response/ACL and physical Android accessibility remain unverified; no backup or recovery proof |
| Configured backup job gaps (not archive status) via `GET /cluster/backup-info/not-backed-up` | DOC [upstream membership report](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster/BackupInfo.pm) + synthetic parser, ACL and route-isolation tests | PVE 8.4/9.2 schema/ACL fixtures and physical Android TalkBack |
| Ambiguous backup job IDs and guest VMIDs omitted even when one copy is malformed | AUTO [both row orders across all three backup reports](229-fix-ambiguous-backup-report-identities.md) | Live report schemas and ACL coverage unchanged |
| Backup schedule destination observations from exact, fresh storage rows | AUTO synthetic exact-node, failed-read and network-race tests, 320dp/200%-text widget regression; no new PVE endpoint | PVE 8.4/9.2 storage ACL and live availability fixtures; not a job preflight or success guarantee |
| Read-only snapshot ancestry, including current-state separation and unresolved links | AUTO synthetic graph and 320dp/200%-text widget regressions; uses the existing snapshot GET only | PVE 8.4/9.2 QEMU/LXC ancestry and partial ACL fixtures, physical Android TalkBack |
| Read-only cluster quorum and reported membership via `GET /cluster/status` | DOC [PVE cluster status](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster.pm) + synthetic ACL, [missing/conflicting data](308-fix-cluster-ha-identity.md), and session-redaction tests | Real PVE 8.4/9.2 single-node/cluster ACL and quorum fixtures, Android accessibility; no mutation gate changed |
| Read-only HA coordinator, local manager, fencing and requested/reported guest state | DOC [Proxmox HA current status](https://github.com/proxmox/pve-ha-manager/blob/c86bca477f4e10763c470526ca33f8e2d656593b/src/PVE/API2/HA/Status.pm#L60-L398) + synthetic projection, ACL and session-redaction tests | PVE 8.4/9.2 fixtures, HA cluster backend variants and physical Android accessibility; not failover or maintenance evidence |
| Read-only Ceph health, raw bytes and separate degraded, misplaced and unfound counts | DOC [PVE Ceph status](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Cluster/Ceph.pm#L322-L346) + AUTO synthetic request, partial metrics, and late reply widget checks | Live PVE 8.4/9.2 with Ceph absent, available and degraded; ACL and physical Android accessibility |
| Read-only Ceph pools and OSDs via one selected online node | DOC [PVE 8.4.22/9.2.26 contracts](184-implementation-ceph-detail.md) + [bounded identity coverage](309-fix-ceph-inventory-scan-coverage.md), request/ACL, 320dp/200% UI and session-redaction tests | Live Ceph present/absent and restricted ACL fixtures; physical Android/TalkBack |
| Read-only service status on one current node; separate activity, execution and unit state | DOC [PVE 8.4.22/9.2.26 node service GET](185-implementation-node-services.md) + synthetic ACL, scope, malformed-response and 320dp/200% widget checks | Live restricted node ACL and service coverage on PVE 8.4/9.2; physical Android/TalkBack |
| Read-only reported node certificate expiry; no live TLS trust inference | DOC [PVE 8.4.22/9.2.26 certificate metadata GET](186-implementation-node-certificates.md) + synthetic exact-node, allowlist, dates and 320dp/200% redaction checks | Live certificate inventory across both PVE lines; physical Android/TalkBack |
| Read-only node disk inventory with SMART probes and partition enumeration disabled | DOC [PVE 8.4/9.2 disk contracts](187-implementation-node-disks.md) + synthetic allowlist, exact-scope GET and 320dp/200% redaction tests and [bounded identity checks](307-fix-node-inventory-identity.md) | Live disk inventory/ACL fixtures and physical Android/TalkBack |
| Read-only node network interface inventory with pending-state activity suppression | DOC [PVE 8.4.22/9.2.26 network index](188-implementation-node-interfaces.md) + synthetic envelope, ACL and scope checks, including 320dp/200% text and [bounded identity checks](307-fix-node-inventory-identity.md) | Live ACL-filtered bridge inventory/staging and physical Android/TalkBack |
| [Local PBS address presets](pbs-endpoint-presets.md) preserve exact HTTPS origin and port without saving or replaying a token | AUTO preferences, absent/443/IPv6 port round-trip, isolated preset UI, stale and same-frame covered dispatch, 320 dp/200% text and existing PBS read-only fixtures | Live PBS 4.2 ACL/certificate checks, Android privacy and hardware accessibility remain open |
| Read-only node package versions; installed distinct from running and no APT update request | DOC [PVE 8.4/9.2 versions GET](189-implementation-node-versions.md) + synthetic exact-scope, installed/candidate and 320dp/200% redaction checks | Live node ACL and package-state fixtures; physical Android/TalkBack |
| Node Inspect groups the existing eight read views without eager requests | AUTO [grouped navigation](190-implementation-node-inspect-workspace.md), compact section menu, 320dp/200% shortcut and existing scoped route tests | Physical Android/TalkBack navigation; endpoint-specific live gates unchanged |
| Scoped storage ISO and container-template listing, read-only and no file transfer | DOC [storage content GET on PVE 8.4/9.2](191-implementation-storage-installer-media.md) + AUTO filtering, exact node/storage, 320dp/200% and late-result checks | Live backend/restricted-ACL and physical Android/TalkBack |
| Read-only maintenance evidence on one selected current node | DOC existing [cluster](169-implementation-cluster-status.md) and [HA](170-implementation-ha-status.md) contracts + AUTO synthetic exact-node scope, ACL, large-text and late-response tests | Live PVE 8.4/9.2 with restricted ACL and HA variants; physical Android; maintenance execution not implemented |
| Read-only ZFS pools on one selected current node | DOC [ZFS index](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Disks/ZFS.pm#L53-L112) + AUTO synthetic path, ACL, health/capacity and route-redaction tests and [bounded identity checks](307-fix-node-inventory-identity.md) | Live PVE 8.4/9.2 ZFS absent, healthy and degraded, ACL and physical Android accessibility |
| Applied SDN zones and virtual networks with independent scoped results | DOC [SDN zone index](https://github.com/proxmox/pve-network/blob/024540f0a61c90d4a39045c1ebbb3e5883a30e84/src/PVE/API2/Network/SDN/Zones.pm#L211-L307) and [VNet index](https://github.com/proxmox/pve-network/blob/024540f0a61c90d4a39045c1ebbb3e5883a30e84/src/PVE/API2/Network/SDN/Vnets.pm#L72-L159) + AUTO synthetic read-mode, ACL-denial isolation, late replies and [bounded identity checks](306-fix-sdn-inventory-identity.md) | Real PVE 8.4/9.2 zone/VNet running-vs-pending and token ACL differences; physical Android access |
| Read-only SDN pending changes, separate from applied state | DOC [pending projection](https://github.com/proxmox/pve-network/blob/024540f0a61c90d4a39045c1ebbb3e5883a30e84/src/PVE/Network/SDN.pm#L141-L190) plus AUTO transport/state, explicit navigation, scoped-removal and [oversized-list presentation checks](306-fix-sdn-inventory-identity.md) | Live PVE 8.4/9.2 pending/moved ACL variants and physical Android accessibility |
| Cluster resource/guest parsing, units and uptime | AUTO [wire-to-controller synthetic replay](201-validation-synthetic-inventory-acceptance.md), including partial 403, revocation and cross-profile identity reuse | Sanitized captures from real 8.4/9.2 and ACL variants; physical devices |
| Optional cumulative guest network/disk byte counters from cluster resources | AUTO synthetic parser/widget tests | PVE 8.4/9.2 counter availability/units/restart-reset fixtures and physical-device accessibility |
| On-demand guest CPU/memory RRD history with route-session isolation and text alternatives | AUTO synthetic parser/gateway/controller/widget tests | PVE 8.4/9.2 QEMU/LXC RRD payload/ACL/resolution fixtures and physical Android accessibility/performance |
| On-demand node CPU/memory RRD history with route-session isolation and text alternatives | AUTO synthetic parser/gateway/controller/widget tests | PVE 8.4/9.2 node RRD payload/ACL/resolution/cluster-forwarding fixtures and physical Android accessibility/performance |
| Same-kind guest CPU/memory comparison on matched RRD samples, including different online nodes in the same profile | AUTO synthetic unit/route coverage and Android CI 45406986657 at the 0.1.75 merged baseline | Live PVE 8.4/9.2 QEMU/LXC RRD/ACL fixtures and physical Android accessibility |
| Two-node historical CPU/memory comparison on exactly matched RRD samples | AUTO synthetic matcher and route tests, including discarding results across inventory replacement; initial Android CI 45355092618 passed | Live PVE 8.4/9.2 node bucket/ACL fixtures and physical Android accessibility |
| Conditional per-storage linear runway scenario with half-window slope and current-capacity consistency guards | AUTO exact-head CI 45353245870 and 45353245880 passed; 476 Flutter tests and ARM64 debug compilation | Live PVE 8.4/9.2 backend/ACL/bucket fixtures and physical Android accessibility; not a statistical forecast or release PASS |
| Bounded retrospective storage RRD comparison with fixed capacity, coverage, timestamp and completeness guards | AUTO exact feature-head CI 45327213971 and 45327213979 passed; 466 Flutter tests and ARM64 debug compilation | Live PVE 8.4/9.2 bucket/ACL/backend fixtures and physical Android accessibility; no forecast or release PASS |
| On-demand per-storage used/total RRD capacity history with route-session isolation and text alternatives | AUTO synthetic parser/gateway/controller/widget tests | PVE 8.4/9.2 storage RRD payload/ACL/resolution/storage-backend fixtures and physical Android accessibility/performance |
| [OS-backed app-lock preview](322-implementation-android-app-lock-preview.md), including route and notification gating | AUTO Flutter lifecycle/route and Android source checks; new enrollment requires a preview build | Real Android capture, biometric and device credentials, lifecycle, TalkBack, and independent security review before enabling standard enrollment |
| [Anonymous Android summary widget](323-implementation-android-health-widget.md) | AUTO bounded counts/age, session revocation, channel payload, native policy and accessible control checks | Physical launcher resize, sleep/process-death redraw and TalkBack |
| [Favorite nodes](324-implementation-node-favorites.md) scoped to connection and endpoint, with warning-first Home | AUTO controller and Android-width widget regressions; no new API calls | Physical touch and TalkBack review |
| [Recent resources](325-implementation-recent-resources.md) from the current foreground inventory | AUTO scope invalidation, exact target revalidation and large-text Home navigation fixtures; no new API calls | Physical touch and TalkBack review |
| PBS 4.2 read-only browser preview with separate HTTPS origin and session-only PBS token; bounded datastore/namespace/group/snapshot responses | SOURCE PBS 4.2 auth docs and historical reference; AUTO transport, ACL result handling, lifecycle and 320dp/200% UI | Live PBS 4.2 contract and scoped/revoked token fixtures; independent security and physical device acceptance |
| Opt-in current QEMU/LXC guest notes, guest-scoped VM.Audit, bounded plain text and no writes | SOURCE reviewed config GET and description schemas on PVE 8.4/9.2 families; AUTO exact API, parsing, auth/identity invalidation and 320dp/200% widget | Live ACL/field availability, physical Android and TalkBack |
| LXC runtime IP lookups, one origin-bound interfaces GET with guest-scoped VM.Audit and no shell | SOURCE pve-container 5.3.6/6.1.29; AUTO direct-list codec, exact method/path, deny/null, guest-kind reuse, 320dp/200% UI | Live PVE 8.4/9.2 running/stopped and restricted ACL fixtures; physical Android accessibility |
| QEMU guest-agent IP lookup, one on-demand origin-bound GET with version-scoped permissions and ephemeral addresses | SOURCE qemu-server 8.4.10/9.2.24; AUTO adapter, parsing/limit, generation/migration/auth/background and 320dp/200% widgets | Live PVE 8.4/9.2 agent present/absent and scoped ACLs, same-node identity, and physical Android accessibility |
| Read-only task audit: exact node/full UPID join between unique current session and recent server rows, with independent state and UTC timestamps | AUTO synthetic identity, duplicate, absent evidence and 320dp/200% detail tests | Live PVE 8.4/9.2 limited-ACL and physical Android accessibility; no causal or historical audit guarantee |
| Foreground in-app incident inbox from explicit node-state problems, failed recent tasks, and failed/unknown session tasks; incomplete task reads retain prior failures | AUTO local incident/controller/widget tests | PVE 8.4/9.2 node/task fixtures, partial-ACL behavior, 200-guest/task performance and physical Android accessibility |
| Separately opted-in Android scheduled guest-CPU thresholds using one bounded `GET /cluster/resources?type=vm` only when enabled guest rules exist; exact QEMU/LXC node+VMID matching, shared consecutive-sample/hysteresis semantics, encrypted selectors and hashed-ID-only runtime state | AUTO source/MethodChannel/native hardening guards + six focused Flutter regressions; [exact-head checks passed](https://github.com/s4daharu/VirtHelm/actions/runs/43355050235) | PVE 8.4/9.2 type-filter/restricted-token/partial-visibility fixtures, physical Android Doze/process-death/OEM behavior and release certification |
| Foreground and opted-in scheduled threshold rules can require a bounded wall-clock minimum duration (0–60 minutes) in addition to 1–10 usable samples; the window starts at the first breaching sample, resets on missing/unusable samples, ignores duplicate snapshot timestamps, and remains a lower bound checked at evaluation time rather than a timer | AUTO JSON/state-machine, widget and MethodChannel payload regressions + native source guards; [exact-head checks passed](https://github.com/s4daharu/VirtHelm/actions/runs/44161259255) | physical Android refresh-interval/Doze/OEM timing behavior, PVE 8.4/9.2 fixture timing and release certification |
| ALERT-02 partial: session-only acknowledgement, needs-review/acknowledged filters, bounded earlier-observation list only after complete foreground evidence | AUTO pure ledger and mobile widget regressions; no new PVE endpoint | Physical Android large-text/TalkBack, intermittent-network and profile-switch review; acknowledgement here remains session-only |
| ALERT-02 mobile incident discovery and batch triage: text/source/severity filtering, explicit confirmation, profile/generation revalidation and unchanged server alert counts | AUTO pure ledger, controller and widget regressions; see [mobile triage](96-implementation-mobile-incident-workflow.md) | Physical Android 320dp/200% TalkBack, network/profile-switch and load testing; [durable history](97-implementation-durable-incident-history.md) and [notification quiet hours/cooldown](98-implementation-foreground-alert-notifications.md) are separate implemented slices |
| Empty stopped QEMU VM creation with typed destination VMID, online-node/fresh-inventory checks, `VM.Allocate` + CPU/memory/options ACL hints, no storage/network/media fields and exactly-one POST | DOC upstream QEMU create contract + AUTO model/gateway/controller/widget regressions | disposable PVE 8.4/9.2 create/ACL/quorum/fault fixtures and physical Android confirmation/accessibility/network-transition testing |
| Unprivileged LXC creation from [unambiguous `vztmpl` content and active `rootdir` storage](300-fix-lxc-discovery-identity.md), with typed VMID, destination/storage ACL hints, one `vzcreate` POST and no credential/network/start/restore fields | DOC upstream LXC/storage contracts + AUTO model/gateway/controller/source regressions | disposable PVE 8.4/9.2 template/storage-plugin/ACL/quorum/fault fixtures and physical Android confirmation/accessibility/network-transition testing |
| Read-only [QEMU and LXC create readiness](347-implementation-create-readiness.md) before typed approval: exact current draft and connection, VMID availability, scoped ACLs, and selected LXC template/rootfs evidence; final submission rechecks independently | DOC existing permission, next-VMID, and same-node storage contracts + AUTO fixture, controller and widget regressions | Live PVE 8.4/9.2 ACL, capacity/plugin and VMID races; physical Android accessibility and network lifecycle |
| Cluster-wide provisioning VMID reservations shared by QEMU/LXC create, clone and power-action guards; generation-bound, session-redacted confirmations; clean post-terminal reconciliation | AUTO synthetic concurrent/race/unknown-outcome/controller/dialog and 320dp/200%-text regressions; see branch cross-check 84 | real cross-client VMID races, ACL-filtered inventory, task/network failure injection and physical Android dialog lifecycle tests |
| Full same-node QEMU/LXC template clone with [GET-only readiness before typed approval](359-implementation-template-clone-readiness.md), exact source and destination ACL paths and VMID assertion, fresh independent revalidation, one POST and [source-bound task tracking](302-fix-clone-task-identity.md) | DOC upstream QEMU/LXC clone contracts + AUTO model/gateway/controller/widget regressions | disposable PVE 8.4/9.2 template/storage/network ACL and cross-client fixtures, task/fault injection and physical Android confirmation/accessibility testing |
| Same-cluster [migration preview before typed approval](333-implementation-guest-migration-preview.md), exact `VM.Migrate`, destination, HA and QEMU local-resource checks; fresh revalidation, one guarded POST, strict migration/HA UPID validation and uncertain-outcome lockout. [HA request acceptance and placement verification](337-fix-ha-migration-placement.md) are separate | DOC QEMU 8.4/9.2, LXC 9.2; LXC 8.4 has no reviewed preflight GET and is blocked. AUTO parser, adapter, controller and widget regressions | Disposable shared/local-storage, HA, ACL, live/offline/restart migration, task/fault fixtures, mixed-version clusters and physical Android confirmation/accessibility/network transitions |
| Stopped QEMU/LXC guarded deletion with exact identity/state revalidation, `VM.Allocate` hint, named guest + VMID confirmation, explicit recovery-backup acknowledgement, exactly-one DELETE, strict qmdestroy/vzdestroy UPID validation and uncertain-outcome lockout; no skiplock/purge/unreferenced-disk options | DOC upstream QEMU/LXC delete contracts + AUTO gateway/controller/source regressions | disposable PVE 8.4/9.2 protected/HA/locked guests, storage ownership, backup policy, ACL/task/fault fixtures and physical Android destructive-confirmation/accessibility/network-transition testing |
| Create-only QEMU/LXC snapshots with [readiness before approval](353-implementation-snapshot-create-readiness.md): exact guest identity, complete `VM.Snapshot` report, readable snapshot list, no pending state or name collision; final revalidation, one `snapname`-only POST, worker identity and uncertain-outcome lockout; no QEMU vmstate | DOC snapshot contracts + AUTO gateway/controller/widget regressions | disposable PVE 8.4/9.2 storage/backend/ACL/lock/task/fault fixtures and physical Android confirmation/accessibility/network-transition testing |
| Guarded QEMU/LXC snapshot deletion and stopped-only non-RAM rollback with type-the-name confirmation, exact fresh normalized snapshot metadata (including pending `snapstate`) and live guest-name revalidation, `VM.Snapshot` for delete and `VM.Snapshot`/`VM.Snapshot.Rollback` for rollback, no `force`/`start`, final stopped-state/status preflight, one DELETE/POST, strict qmdelsnapshot/vzdelsnapshot and qmrollback/vzrollback UPID validation, and uncertain-outcome lockout | DOC upstream QEMU/LXC snapshot contracts + AUTO model/gateway/controller/widget/source regressions | disposable PVE 8.4/9.2 snapshot storage/backend/lock/ACL/task/fault fixtures, `VM.Audit`/list-permission variants, RAM-state rollback design and physical Android confirmation/accessibility/network-transition testing |
| One-off QEMU/LXC vzdump backup start with exact identity/state revalidation, `VM.Backup` hint, fresh [unique same-node active backup-storage recheck](299-fix-backup-preflight-storage-identity.md), `Datastore.AllocateSpace` hint, one `vmid`/`storage`/`mode=snapshot` POST, strict vzdump UPID validation and uncertain-outcome lockout; no pruning/hooks/tuning/archive-verification/restore | DOC upstream vzdump/access-control contracts + AUTO gateway/controller/source regressions | disposable PVE 8.4/9.2 QEMU/LXC directory/NFS/CIFS/PBS-style storage, ACL/full-storage/lock/task/fault fixtures and physical Android confirmation/accessibility/network-transition testing |
| Exact-guest read-only backup archive visibility with active backup-storage scoping, `content=backup` + exact VMID GET, QEMU/LXC volume-ID identity filtering, bounded reviewed metadata, newest-first display and session/storage redaction; no checksum/PBS verification/restore claim | DOC storage-content/VMID contract + AUTO parser/gateway/controller/widget/source regressions | disposable PVE 8.4/9.2 directory/NFS/CIFS/PBS-backed content schemas, ACL/reused-VMID/large-list/failure fixtures and physical Android accessibility/network-transition testing |
| Backup validation confidence card derived only from loaded exact-guest archive visibility plus newest recent vzdump task; states are Not assessed / Insufficient evidence / Partial evidence and can never become verified/restorable without separate integrity/restore evidence | DOC PBS verification boundary + AUTO model/widget/source regressions | real PBS verification-state integration, independent restore evidence, PVE/PBS fixtures and physical Android accessibility testing |
| [Local restore-test reports](328-implementation-restore-test-reports.md) for one exact visible archive | AUTO synthetic archive/date identity, profile-scoped persistence, and navigation; reported by the user, not verified by VirtHelm | Separate server verification and actual restore evidence |
| [PBS snapshot verification filter](332-implementation-pbs-verification-filter.md) over loaded snapshots | AUTO synthetic local filtering, showing server-reported states including unknown; no verification tasks or extra requests | Live PBS 4.2 and physical UI acceptance |
| GET-only same-node alternate-VMID restore planning/conflict preflight for one visible exact-guest archive; fresh clean inventory, exact archive re-read, target VMID conflict, type-compatible storage, `VM.Allocate` and `Datastore.AllocateSpace` hints; no restore mutation, overwrite or cross-node path | PLAN/DOC existing read contracts + AUTO model/controller/widget/source regressions | disposable PVE 8.4/9.2 archive/storage/ACL/reused-VMID fixtures, physical Android accessibility/network lifecycle, and independently reviewed restore mutation contract before any write |
| QEMU/LXC [single power receipt and post-worker evidence](263-validation-guest-power-version-matrix.md): one POST, exact direct worker and token binding, independent same-guest state, session-only unknown hold including unverified HA delegation | DOC pinned QEMU/LXC/manager contracts + AUTO socket-free matrix, direct action routes and controller fault guards | Disposable 8.4/9.2 mutation/ACL/HA tests; no live compatibility, HA convergence, reboot-uptime proof or durable hold claimed |
| Mutation single-flight, stale/profile race rejection, unknown timeout lockout | AUTO | network fault injection against real PVE |
| Final `/status/current` preflight for migration/snapshot/backup/deletion; deletion name drift rejection; new guest-operation dialog session redaction/TLS context; restore server-side VMID collision assertion and stale-evidence invalidation | DOC existing read contracts + AUTO controller/model/widget regressions; bounded 9.2.26 GET/parser smoke evidence in audit 93 | disposable dual-version mutation/fault/ACL/backend matrix and physical Android lifecycle/accessibility/TLS review |
| Task-detail terminal success requires stopped + OK exit status | AUTO | live successful/failed task fixtures |
| Node task-list RUNNING/archive-result normalization | source-inspected + AUTO | live 8.4/9.2 task-list fixtures |
| Storage partial 403/malformed handling and no shared-total summation | AUTO | local/shared/PBS-backed PVE storage fixtures |
| [Global resource search](327-implementation-global-inventory-search.md) over the current active profile, with exact resource routes and no new requests | AUTO synthetic search, refresh, foreground/session redaction and 320dp/200% text | Physical TalkBack and large real inventories |
| Guest search/favorites/type/node filters/sorting and profile-scoped saved views | AUTO local model/repository/controller/widget coverage | 200-guest physical-device accessibility/performance evidence |
| Guest tag/pool discovery, search/filtering and saved-view compatibility | DOC upstream tag contract + AUTO local parser/filter/widget coverage | PVE 8.4/9.2 tag/pool field + ACL/case/nested-pool fixtures and physical-device accessibility/performance |
| Connection cancellation/profile-deletion local persistence cleanup | AUTO race/malformed-metadata regression coverage | Android Keystore/process-death/device-loss validation |
| Android minSdk 26, release Internet, no cleartext/backup, no debug release signing | AUTO generated-runner CI | merged release-manifest/device backup and signing tests |
| Reproducible Flutter dependency graph | AUTO committed lock + pinned Flutter 3.44.4 | deliberate dependency/security update review |
| Android default-network callback and post-loss action guard | AUTO synthetic controller/native bridge tests | physical airplane-mode, isolated-LAN, VPN and process-death tests |
| Contextual TLS exception labels without permanent banner | AUTO source/widget tests | physical Android accessibility and TLS security review |
| Shared Material 3 status/component foundation and scoped MaterialApp rebuild | AUTO widget tests + analyzer | physical Android TalkBack/contrast/200% text, 360/393/412dp screenshots and performance benchmarks |
| Screen-level recovery actions, clear-filter paths and incident severity summary | AUTO widget tests + analyzer | physical Android touch-target/TalkBack/200% text and state-transition review |
| Bounded foreground/scheduled notification targets: only one opaque SHA-256 digest in the intent; shared native resolution accepts one current profile/session incident; scheduled attribution uses only the new run's exact identity and stays generic for multiple/mixed new evidence or unattributable identities | AUTO Flutter channel/controller/widget regressions, source/native hardening guards and shared foreground compatibility | physical Android cold/warm notification taps, OEM secure-lock-screen behavior, WorkManager delivery timing and PVE 8.4/9.2 release validation |
| Scheduled Android checks discard obsolete runs after disable, profile edit/removal or rule sync | AUTO generated-runner guards for configuration checks at GET boundaries and before state/notification publication | physical Android concurrent edit/disable, process death and WorkManager lifecycle |
| Signed prerelease split contains the expected native ABI only | AUTO offline ZIP fixtures execute the release verification step with synthetic signer output | exact-SHA prerelease and independent signing/device verification |
| Guest, node and storage history plots [show actual elapsed time](192-implementation-elapsed-history.md) and do not interpolate missing readings | AUTO timed plot positions, exact point selection, coincident readings, keyboard/table and scope regressions | Physical Android TalkBack and live 8.4/9.2 sample coverage |
| [Explicit guest IP copy](193-implementation-copy-guest-ip.md) passes only the current numeric address and requests a redacted Android clipboard preview | AUTO QEMU/LXC widget scope and exact-payload tests; generated native bridge checks | Physical Android clipboard/TalkBack and OEM keyboard behavior |
| [Read-only storage guest volumes](194-implementation-storage-guest-volumes.md) only on exact node/storage and selected supported kind; paths, unverified size and ambiguous identifiers excluded | AUTO scoped gateway/filter, volume parser, same-name storage and expiry widget regressions | Live storage backends and ACLs on PVE 8.4/9.2, physical Android/TalkBack |
| [Local node workload browsing](196-implementation-node-workloads.md) reflects the exact current inventory and never follows a stale VMID | AUTO widget coverage of node, type, template, search and expiry | Live migration/ACL and physical Android TalkBack |
| [Local guest power review](197-implementation-guest-power-review.md) reports evidence per selected target, expires obsolete drafts, and cannot submit commands. Optional [read-only checks](330-implementation-guest-power-checks.md) add permission hints and current status. | AUTO synthetic 320dp/200% text, mixed outcomes, expiry and GET-only request checks (including placeholder nodes and contradictory VMID/template replies) | Live authorization, batch execution/reconciliation and physical Android TalkBack remain open (AC-07 partial) |
| [Node firewall settings](198-implementation-node-firewall.md) project only reported options from one current node | AUTO scoped GET, denial, missing and invalid fields, 320dp/200% text and late-response suppression | Live 8.4/9.2 ACLs and physical Android TalkBack; no rule or enforcement claims |
| [Datacenter firewall settings](199-implementation-datacenter-firewall.md) keep cluster and node evidence separate and do not infer temporary state enforcement | AUTO exact GET, root ACL denial, policy and temporary-state parsing, independent display and expiry at 320dp/200% text | Live 8.4/9.2 ACLs, effective rules and physical Android TalkBack remain open |
| [Guest firewall settings](200-implementation-guest-firewall.md) expose reported options for one current guest without inferring defaults | AUTO exact QEMU/LXC GET, denial, migration and background expiry, 320dp/200% text | Live guest-scoped ACLs, effective rules and physical Android TalkBack remain open |
| [Node clock and time zone](204-implementation-node-clock.md) display reported UTC and same-reading offset without inferring synchronization | DOC pinned 8.4/9.2 GET handlers + AUTO payload, denial and scope expiry at 320dp/200% text | Live PVE clock/ACL readings and physical TalkBack; no sync or writes |
| [PBS Back and Up cancel pending child reads](205-fix-pbs-pending-navigation.md); late replies cannot replace the parent | AUTO Dio cancellation before headers and during streaming; narrow large-text navigation tests | Physical Android Back and TalkBack; live PBS 4.2 and ACL acceptance remain open |
| [PVE/PBS isolation](206-validation-cross-service-isolation.md) with same-host origins and overlapping guest/group IDs | AUTO exact generated GET, headers, port, anonymous PBS probe and isolated 401/close | Partial AC-14: live PVE/PBS, PDM, and independent security review remain open |
| [Scheduled threshold sample validity](219-fix-scheduled-threshold-samples.md) rejects unavailable resources and duplicate VMIDs | Kotlin fixtures with generated-worker wiring check | No physical WorkManager or live backend acceptance claim |
| [Foreground threshold sample validity](218-fix-foreground-threshold-samples.md) excludes ineligible CPU targets and inconsistent storage capacity | AUTO offline/stopped/template/duplicate and invalid capacity fixtures | Partial AC-10; live/device checks remain separate |
| [Resume refresh follow-up](217-fix-resume-refresh-followup.md) obtains one current read after an earlier pending read | AUTO repeated resume, background cancellation and 401 checks | Physical Android and live network recovery remain open |
| [Foreground alert freshness](216-fix-foreground-alert-evidence.md) prevents expired or interrupted reads from clearing an incident | AUTO delayed supplemental reads and failed inventory poll fixtures | Partial AC-10; live network and physical Android remain open |
| [Incident detail navigation](295-fix-incident-detail-entry.md) retains signals without opening stale or ambiguous targets | AUTO foreground-session, exact node, duplicate VMID and storage-evidence widget fixtures | Partial AC-02/03 UI evidence; live and physical checks remain open |
| [Maintenance review inventory scope](296-fix-maintenance-review-inventory-scope.md) expires an older review on refresh | AUTO controller/widget tests with a delayed HA reply and new workload inventory | Read-only isolation; live and physical checks remain open |
| [Node workloads entry scope](297-fix-node-workload-entry-scope.md) rejects obsolete inventory and read sessions | AUTO widget at 320dp/200%, refresh, guest movement and network loss | Read-only AC-02/03 UI evidence; live and physical gates open |
| [Reported PBS verification](215-implementation-pbs-verification-report.md) projects only recognized optional snapshot status | AUTO existing GET scope, unknown and malformed values, and 320dp/200% display | No integrity or restore guarantee; exact live PBS and phone checks remain open |
| [QEMU guest filesystem observations](214-implementation-guest-filesystems.md) show reported used and total capacity for a current VM | SOURCE qemu-server 8.4.10/9.2.24 and QEMU schema; AUTO fixed GET, parser bounds and late reply checks | Live agent/ACL, host vs guest semantics and physical Android acceptance remain open |
| [Socket-free QEMU/LXC shutdown matrix](263-validation-guest-power-version-matrix.md) checks both synthetic version labels | AUTO real Dio/controller task lifecycle, timeout, live state disagreement, denied preflight and relocation during verification | Partial AC-04/05/06; live PVE, other actions and physical process-death evidence remain open |
| [Guest backup task evidence](227-fix-backup-task-evidence-scope.md) requires the same node and VMID and a complete recent-task read | AUTO Recovery view with a foreign-node task and stale history | Not proof of archive identity, integrity or restore success |
| [Scheduled alert confirmation](226-fix-scheduled-threshold-confirmation.md) bounds pending counts, recovers old overflows and restarts after clock rollback | AUTO pure Kotlin fixtures and generated Android wiring | Physical WorkManager, clock changes and live PVE remain unverified |
| [PBS snapshot size](225-implementation-pbs-snapshot-size.md) displays only the exact selected snapshot’s reported size, when usable | DOC upstream aggregation + AUTO bounded parser, duplicate and wrong-target rejection, and accessible display | Live PBS 4.2 and physical Android acceptance open; not storage or restore sizing |
| [PBS preview conflicts](281-fix-pbs-preview-conflicts.md) suppress ambiguous metadata beyond the display cutoff | Synthetic response bounds and scoped identity checks | No live PBS, backup integrity or restore claim |
| [PBS navigation scope](282-fix-pbs-observation-navigation.md) binds row actions to the loaded result | Synthetic old-row callback under a different datastore and current-row navigation | No live PBS or physical Android acceptance |
| [Packaged policy release gate](238-validation-release-policy-gate.md) checks both signed ABI splits before publication | AUTO release-block fixture rejects either failing split without output paths | Exact hosted release and physical acceptance remain separate |
| [Packaged Android application flags](237-validation-compiled-apk-policy.md) independently checked in signed APKs | AUTO manifest-format rejection fixtures and both 0.1.193 signed splits | Physical Android backup and transport policy acceptance remain open |
| [Capacity drill-down](236-implementation-capacity-drilldown.md) opens exact node, guest or storage details from current readings | AUTO stale-tap and exact shared-storage fixtures; no added calls or actions | Live and physical navigation acceptance remains open |
| [Capacity source coverage](235-fix-capacity-source-coverage.md) keeps current memory evidence independently of storage availability | AUTO controller provenance, storage redaction and widget transition tests | Live ACL and physical Android acceptance open |
| [Scheduled task completion](239-fix-scheduled-task-completion-evidence.md) cannot advance alert state on unknown results or invalid times | JVM status/time fixtures and source integration | Live PVE clock skew and Android WorkManager runtime remain open |
| [Conflicting task results](240-fix-conflicting-task-results.md) never imply success or failure | Synthetic task-list to incident/backup regression and JVM fixtures | Live PVE field combinations and Android WorkManager runtime remain open |
| [Task detail entry session](285-fix-task-detail-entry-session.md) rejects queued taps across profiles, read epochs and replaced rows | AUTO task list, incident and deferred-route widget checks | Physical Android and live Proxmox acceptance open |
| [Mixed-ACL detail acceptance](286-validation-mixed-acl-details.md) separates missing or denied detail evidence from positive observations | AUTO Controller and Dio fixtures for both version labels, with socket-free GET allowlist | Live PVE-H02, physical Android and security review open |
| [Backup job gap archive drill-down](289-implementation-backup-gap-archive-drilldown.md) requires an exact current guest and explicit tap | AUTO widget test for exact target, no automatic reads, wrong kind, duplicate ID and obsolete tap | Live Proxmox ACL and physical Android checks open |
| [Foreground threshold recovery wire matrix](288-validation-foreground-alert-wire.md) retains alerts through missing or denied evidence | AUTO socket-free guest CPU, storage and incident history checks for both version labels | Live Proxmox and scheduled Android acceptance open |
| [Storage content name filter](287-implementation-storage-content-filter.md) applies only to loaded names and expires with read scope | AUTO narrow large-text installer and volume widget tests | Physical Android and live PVE ACL acceptance open |
| [Storage history read scope](241-fix-storage-history-read-session.md) rejects late replies and clears loaded views after read loss | Controller network-epoch and widget regressions | Physical Android and live Proxmox network/recovery evidence open |
| [Node history read scope](242-fix-node-history-read-session.md) clears loaded charts and peer comparisons and ignores late results | Controller recovery and widget chart/table/peer regressions | Physical Android and live network/ACL validation remain open |
| [Guest history read scope](243-fix-guest-history-read-session.md) rejects ambiguous VMIDs and clears charts, tables and peer comparisons | Controller recovery and widget cross-node comparison/table regressions | Physical Android and live network/ACL validation remain open |
| [Capped recent tasks](244-fix-recent-task-coverage-limit.md) report known omissions without resolving earlier alerts | Synthetic multi-node response and controller retention regressions | Live cluster and physical Android acceptance remain open |
| [Recent-task scan coverage](310-fix-recent-task-scan-coverage.md) checks returned identities beyond the display window | Synthetic tail conflict, scan boundary and independent-node tests | Live task response and ACL validation remain open |
| [Backup reporting identity coverage](311-fix-backup-report-scan-coverage.md) protects schedules, inclusion, volume counts and job-gap rows | Synthetic tail duplicates, oversized reports and large-text fixtures | Live scheduler ACL and Android acceptance remain open |
| [Recovery inventory identity coverage](312-fix-recovery-inventory-scan-coverage.md) checks archive and snapshot identities past the display limit | Synthetic GET and recovery widget fixtures | Live ACL, device and recovery validation remain open |
| [Guest filesystem identity coverage](313-fix-guest-filesystem-identity-coverage.md) withholds disputed mount readings | Synthetic tail conflict, exact scan limit and large-text warning | Live agent and Android validation remain open |
| [Storage inventory identity](245-fix-storage-inventory-identity.md) rejects ambiguous and wrong-node entries while keeping independent pools | Synthetic multi-node storage response fixture | Live PVE 8.4/9.2 field and ACL evidence remain open |
| [Scheduled storage identity](246-fix-scheduled-storage-identity.md) rejects coerced, aliased and wrong-node rows | Native JVM identity fixtures and worker integration type-check | Live Proxmox and Android WorkManager acceptance remain open |
| [Native scheduled CI gate](247-validation-native-scheduled-ci.md) runs both production-helper fixture sets before automatic signed release | Offline same-Gradle JVM fixtures and workflow wiring assertions | Android WorkManager runtime and live acceptance remain open |
| [Manual release checks](248-validation-manual-release-checks.md) run native and benchmark checks before loading signing credentials | Offline execution of the real workflow command with success and failure stubs; native fixtures run separately | A manual signed dispatch and live/device acceptance are not exercised |
| [Restore destination evidence](339-implementation-restore-destination-evidence.md) rejects known VMID conflicts and withdraws stale checks without reserving a target | AUTO synthetic inventory/storage refresh, local reservation and in-flight read-only evidence checks | Live PVE ACL and restore execution remain unverified |
| [Backup archive identity](249-fix-backup-archive-identity.md) omits all copies of duplicates and guards restore planning against truncation | Synthetic gateway and controller fixtures | No live archive/restore execution or physical Android evidence |
| [Backup archive read scope](250-fix-backup-archive-read-session.md) expires results and open review when evidence becomes stale | Synthetic controller recovery/late 401 and widget restore-dialog fixtures | Physical Android and live storage ACL tests are outstanding |
| [Guest snapshot read scope](251-fix-guest-snapshot-read-scope.md) clears stale listings, ancestry and reviews | Synthetic read recovery, late status and large-text widgets | Physical Android and live snapshot ACL evidence remain open |
| [Snapshot identity coverage](252-fix-snapshot-inventory-identities.md) omits ambiguous recovery points and blocks review from incomplete listings | Synthetic GET parsing and widget review checks | Live snapshot ACL and physical Android evidence remain open |
| [Maintenance membership evidence](253-fix-maintenance-membership-evidence.md) omits conflicting member identities and suppresses ambiguous responding-node labels | Synthetic cluster response fixtures; maintenance uses the same parser | No new mutation gate or live 8.4/9.2 evidence |
| [Scheduled node evidence](254-fix-scheduled-node-evidence.md) preserves prior incident state after an incomplete node response | JVM fixtures for duplicate and malformed node samples | Live PVE and physical Android WorkManager acceptance remain open |
| [Scheduled settings scope](255-fix-scheduled-settings-configuration-scope.md) expires an open page after connection changes, including token replacement | Widget fixtures for loaded and late status | Physical WorkManager and live authentication remain open |
| [Scheduled check timing](268-fix-scheduled-check-timing-copy.md) explains delays before opting in and labels the interval as requested | Socket-free widget fixture for opt-in, 15-minute selection and evidence wording | Physical Android WorkManager timing and delivery remain open |
| [Restore preflight evidence](269-fix-restore-preflight-evidence-copy.md) never presents archive visibility as integrity or recoverability | Fixture checks complete and blocked result cards | Restore execution and live archive checks remain gated |
| [Opt-in archive configuration evidence](restore-archive-configuration-evidence.md) shows only typed positive declarations from an exact supported archive with a one-shot bounded GET | DOC pinned PVE extractconfig + socket-free raw adapter, controller and Guest route coverage | Live authorized storage/ACL and physical Android checks remain open; no isolation, capacity, integrity or restore assurance |
| [Restore ACL evidence](279-fix-restore-preflight-acl-evidence.md) distinguishes denied reads from missing privileges and refuses conflicting source VMIDs | Synthetic controller cases preserve known observations on blocked plans | No restore execution or live restricted-ACL evidence |
| [Socket-free restore contract](280-validation-restore-read-contract.md) checks the exact GET-only flow and blocked evidence for both guest kinds | Production controller and Dio gateway with synthetic version labels | No live server, restore mutation, or physical-device evidence |
| [Backup foreground read scope](270-fix-backup-foreground-read-scope.md) expires archive and preflight results when leaving the app | Synthetic lifecycle tests for late archive data, late preflight 401, and new on-demand reads | Physical Android lifecycle and live PVE ACL acceptance remain open |
| [Backup comparison storage freshness](271-fix-backup-comparison-storage-freshness.md) disallows retained storage targets after a failed refresh | Synthetic controller fixture covers failure and partial recovery | Physical Android and live storage ACL acceptance remain open |
| [Incomplete archive evidence](272-fix-backup-incomplete-evidence.md) is not evidence of absent backups | Synthetic model and widget checks for empty incomplete responses | No integrity, restore, or live acceptance claim |
| [Archive refresh evidence](273-fix-backup-refresh-evidence.md) does not display past results as current during explicit refresh | Held-response widget test on Backups and Recovery Evidence | Live PVE and Android accessibility acceptance remain open |
| [Task log page evidence](274-fix-task-log-page-evidence.md) distinguishes incomplete from empty and shows only unambiguous lines | Synthetic API and widget checks for duplicate, wrong-page and oversized responses | Live task-log ACLs and Android accessibility remain open |
| [Task details foreground scope](275-fix-task-log-foreground-scope.md) expires status and log data when leaving the foreground | Synthetic controller and widget lifecycle checks | Physical Android lifecycle and live ACL acceptance remain open |
| [Storage content identity limits](276-fix-storage-content-identity-limit.md) exclude conflicts before projection | Synthetic media and volume boundary tests and a large-text widget check | Live storage ACL and Android acceptance remain open |
| [Performance history foreground scope](283-fix-history-foreground-scope.md) expires guest, node and storage readings and drops obsolete 401s | Synthetic controller checks for all three resources and production-controller storage sample-table widget check | Physical Android lifecycle and live Proxmox acceptance remain open |
| [Storage history current overview](277-fix-storage-history-current-overview.md) requires a current target even if the connection remains valid | Synthetic controller checks for retained rows and stale responses, plus same-connection redaction and reload widget coverage | Live storage ACL and Android acceptance remain open |
| [Release acceptance handoff](278-release-acceptance-handoff.md) provides device and dual-version lab cases and an evidence record | Documentation checked for local links; no manual cases executed | Physical Android, live PVE and independent review remain open |
| [Scheduled guest CPU identity](256-fix-scheduled-guest-cpu-identity.md) rejects inconsistent inventory before evaluating samples | JVM fixtures for malformed identity, duplicate VMIDs and independent readings | Physical WorkManager and live PVE ACL remain open |
| [Scheduled read failures](257-fix-scheduled-partial-read-failures.md) keep independent observations without marking a run complete | JVM transport/error fixtures and generated worker wiring | Physical WorkManager and live PVE remain open |
| [Backup schedule foreground scope](258-fix-backup-schedule-foreground-scope.md) hides old jobs and rejects stale reads and refresh controls | Controller and widget tests for background, resume and reopening | Physical Android and live PVE ACL remain open |
| [HA status identity](259-fix-ha-status-identity-conflicts.md) withholds conflicting manager, fencing and service records | Parser fixtures and node Maintenance review widget | Physical Android and live HA fields and ACL remain open |
| [Ceph inventory identity](260-fix-ceph-inventory-identity-conflicts.md) withholds disputed pools and OSDs | Pre-parse identities and regressions in both row orders | Physical Android and live Ceph/ACL remain open |
| [Authentication-loss notification](261-fix-auth-loss-publish-before-cache-cleanup.md) invalidates live views before disk cleanup finishes | Socket-free 401 with held cache erasure | Physical Android and storage behavior remain open |
| [Queued authentication-loss cache guard](262-fix-auth-loss-queued-cache-read-guard.md) prevents same-profile offline replay | Socket-free reselection while the local write queue is held | Physical Android and process-death checks remain open |
| [ZFS foreground observation scope](264-fix-zfs-foreground-observation-scope.md) clears loaded pools and ignores late 401s | Widget lifecycle and socket-free held response | Physical Android and live PVE/ACL evidence remain open |
| [Scheduled failed-task identity](234-fix-scheduled-task-identities.md) requires a bounded, unambiguous per-node response before updating alerts | JVM policy fixtures and generated worker integration check | Live subtask shape, WorkManager and physical delivery still open |
| [Foreground alert confirmation](233-fix-foreground-threshold-clock.md) restarts a pending window after backward time and caps samples | AUTO clock rollback, duration and clear-threshold fixtures | Physical Android wall-clock behavior remains open |
| [Recent task history identity](232-fix-task-history-row-identity.md) binds rows to their requested node and omits duplicate UPIDs | AUTO bounded response, wrong-node and conflicting-status fixtures | Live 8.4/9.2 report shape and scope remain open |
| [Task inspection read session](231-fix-task-inspection-session.md) releases loaded pages and drops late results on network/authentication loss | AUTO controller and widget invalidation, partial 403 and bounded paging | Live ACL changes and physical Android recovery remain open |
| [Ambiguous PBS group counts](230-fix-pbs-duplicate-group-counts.md) are omitted while exact group navigation remains available | AUTO duplicate-order, namespace, disjoint type and unchanged child request tests | Live PBS and physical Android acceptance unchanged |
| [Offline signed APK verifier](224-validation-signed-apk-verifier.md) checks trusted digests, exact signing identity, version and split | AUTO positive real ARM64/ARMv7 prerelease and negative fixtures | Complements REL-01; not release provenance, independent security review or phone testing |
| [Multi-guest power review findings](223-fix-guest-power-review-findings.md) prioritize blockers and discard an obsolete snapshot | AUTO socket-free Dio request counts, mixed target findings, and 320dp/200% display | Partial AC-07; this local step alone is not current status, effective authorization or batch execution |
| [Guest OS](222-implementation-guest-os.md) reports only the guest agent’s OS name, kernel release/build and architecture for an exact current VM | DOC pinned 8.4/9.2 source + AUTO parser, fixed GET, denied read and 320dp/200% stale-read tests | Live PVE agent/ACL and physical Android acceptance open |
| [PBS parent navigation](221-implementation-pbs-parent-browse-position.md) keeps filter and page while re-reading the exact parent | AUTO 320dp / 200% text, changed parent response, no stale rows and cancellation regressions | Physical Android navigation and live PBS ACL evidence remain open |
| [Saved task incident privacy](220-fix-saved-task-incident-privacy.md) keeps raw task errors out of durable incident details | AUTO failed server task projection, history update and startup cleanup across saved profiles | Partial AC-12; does not validate device storage remnants, backups or live server text |
| [Connection input privacy](212-implementation-connection-input-privacy.md) re-masks a revealed PVE token and opts sensitive PVE/PBS fields out of keyboard learning | AUTO lifecycle, step navigation and input-option widget tests | Partial AC-12; physical task-switcher/keyboard policy and independent review remain open |
| [PBS local filter](211-implementation-pbs-local-filter.md) searches all loaded rows without extra server reads | AUTO 320dp/200% widget tests, partial result and lifecycle handling | No live PBS or physical Android acceptance claim |
| [Android version marker comparison](284-validation-android-version-markers.md) compares packaged AndroidX and Kotlin coroutines metadata across splits | AUTO digest, ABI, bounds and partial-evidence checks; exact 0.1.245 release pair smoke | Partial REL-01: not a complete APK SBOM or dependency attribution |
| [APK executable inventory](210-validation-apk-component-inventory.md) identifies and hashes packaged DEX and native files in each exact release split | AUTO digest/layout/bounds tests; both 0.1.166 signed APKs checked locally | Partial REL-01: no Gradle/Maven dependency attribution, licensing, or vulnerability scan |
| [Flutter dependency inventory](207-validation-flutter-dependency-inventory.md) reports resolved runtime/development scope and lockfile digest | AUTO deterministic graph and scope checks; local pinned SDK smoke | Partial REL-01: not an APK SBOM, attestation, or license/vulnerability review |
| [Guest configuration clears when its scope expires](208-fix-guest-configuration-freshness.md) and does not accept late responses | AUTO exact guest controller, late network reply, and stale/returning view coverage | Live PVE ACL and physical Android lifecycle remain open |
| [Guest Access clears obsolete permission hints](209-fix-guest-permission-freshness.md); late responses cannot change current authorization evidence | AUTO background-expired 401 and 320dp/200% report invalidation | Live PVE token/ACL change and physical Android lifecycle remain open |
| 200-guest responsiveness/accessibility targets | AUTO synthetic guest fixture and host exercise; [profile trace harness](195-implementation-guest-benchmark.md) and [per-run frame summary tooling](203-validation-guest-frame-reports.md) available | PENDING representative phone timings, TalkBack, and font scaling |
| Ticket/MFA, console, PBS/PDM and high-risk operations | PLAN/deferred | separate milestone RFC/integration gates |

**Rule:** automated tests and a debug APK do not establish server/device/release correctness. Never enter target-environment `PASS` without the sanitized evidence required by `docs/10-test-strategy.md` and `docs/19-definition-of-done.md`.

The [socket-free PVE ticket-reply contract](316-validation-pve-ticket-reply-contract.md) checks malformed replies, exact realm/user, and first-factor classification. Live ticket authentication and MFA on PVE 8.4 and 9.2 remain unverified.

The [offline ticket attempt guard](317-validation-pve-ticket-attempt-lifecycle.md) checks cancellation, replacement, wrong-origin and replayed replies, and local expiry without enabling ticket login.

The [QEMU proxy reply fixture](329-validation-qemu-console-contract.md)
checks exact completed ticket and guest identity, explicit graphical display
type, permission hints and bounded response parsing. The caller supplies
fresh foreground evidence. It opens no
socket and does not establish login, console authorization, or live VNC
compatibility.

The [guest-terminal fixture](331-validation-guest-terminal-fixture.md) checks explicit
QEMU serial and LXC device eligibility and bounded, generation-owned local
session state. No terminal network path, UI, guest SSH, or host shell is enabled.

The [QEMU exchange fixture](335-validation-qemu-console-exchange.md) covers one
HTTPS-to-WSS intent with the same host and port, time bounds, deterministic teardown and
explicit-only reconnect. It adds no live transport. The
[bulk reconciliation fixture](334-implementation-guest-power-outcomes.md)
checks independent task identity, unknown outcomes, and fresh inventory
evidence with no batch mutation path.

[Node firewall rule summaries](340-implementation-node-firewall-rule-summaries.md) use an
explicit scoped GET with no automatic retry. Local tests check denial, partial
data, duplicate positions, redaction and expiry at 320 dp and 200% text.
They do not establish live ACL behavior or rule enforcement.

The [Raw framebuffer fixture](338-validation-qemu-raw-framebuffer.md) parses
bounded fragments and revokes frames when the simulated exchange expires or
invalidates. No console transport, negotiation, user input or UI is enabled.

The [Datacenter firewall summary](345-implementation-datacenter-firewall-rule-summaries.md)
uses a separate explicit GET and bounded, redacted projection. Local fixtures
cover denied, stale and partial responses; enforcement and live ACLs are not
inferred.

The [PBS garbage collection status](346-implementation-pbs-garbage-collection-status.md)
reads the exact previously visible datastore, displays reported state and
timestamps only, and leaves PBS execution, retention and integrity unchanged.

The [guest-power journal fixture](344-validation-guest-power-recovery-journal.md)
exercises authenticated image reopening and uncertainty holds, not actual
device persistence, anti-rollback or a live operation.

The [local QEMU fixture viewer](343-validation-qemu-fixture-viewer.md) renders
bounded synthetic pixels, handles narrow and large-text layouts, and revokes
images when covered, backgrounded or invalidated. It is not routed or enabled
in the installed app and does not establish device or console acceptance.

[Guest firewall summaries](351-implementation-guest-firewall-rule-summaries.md) add one explicit guest-scoped
GET with a bounded, redacted projection. Denied and stale reads do not
replace existing settings; live ACLs and rule enforcement remain unverified.

[PBS verification job summaries](352-implementation-pbs-verification-job-summaries.md) read an exact visible
datastore, show only bounded reported metadata, and do not evaluate
snapshot coverage, integrity, or restore success.

[Snapshot create readiness](353-implementation-snapshot-create-readiness.md) checks exact guest permissions
and the visible snapshot list before confirmation. Submission revalidates
independently. No disk compatibility, live storage/ACL behavior, RAM capture,
or Android accessibility certification is inferred.

The [offline console demo](349-validation-qemu-console-demo.md) is off by default and confined
to an opt-in debug entrypoint. The [anchored disk fixture](350-validation-guest-power-anchored-disk-fixture.md)
uses actual temporary files and a simulated trust anchor. Neither provides
live console transport, production write recovery, or physical-device acceptance.

[Passive node disk media](357-implementation-node-disk-media.md) uses the unchanged disk-list GET and
skips SMART. Tests cover allowlisted media, bounded reported RPM, a local
filter, exact observation identity, and scope loss. Live ACLs and physical
Android accessibility remain unverified.

[PBS prune job summaries](358-implementation-pbs-prune-job-summaries.md) read from one visible datastore
and show bounded server-reported metadata without changing retention or
running jobs. Live PBS 4.2 ACL and scheduling acceptance remain open.

[Offline terminal preview](355-validation-guest-terminal-text-preview.md) and [batch journal handoff](356-validation-batch-power-journal-handoff.md)
validate synthetic text and an offline recovery fixture respectively.
Neither enables real terminal traffic, batch submission, or production
restart recovery.

[Snapshot-create review scope](361-fix-snapshot-create-review-scope.md) rejects a stale approving
route before the first final verification read. Synthetic navigation and
scope fixtures do not replace live Proxmox and physical Android checks.

[Clear individual Tasks filters](363-implementation-task-filter-removal.md) checks immediate local removal
without resetting other filters or issuing a read; physical TalkBack
acceptance remains open.

[PBS visible datastore browsing](362-fix-pbs-content-datastore-scope.md) scopes namespace, group and
snapshot reads to the current visible datastore without adding an API
route. Live PBS 4.2 ACL and physical Android acceptance remain open.

[Snapshot rollback and deletion confirmation](365-fix-snapshot-rollback-delete-review.md) rechecks the
typed name and originating app route before dispatching an existing
controller action. It adds no mutation and does not replace live
PVE 8.4/9.2 rollback/delete or physical Android lifecycle checks.

[PBS job namespace search](366-implementation-pbs-job-namespace-search.md) matches the displayed namespace of an
already-loaded verification or prune job. This local discovery aid adds
no request and does not establish live PBS 4.2 or Android acceptance.

[Storage reported-content filtering](367-implementation-storage-reported-content.md) filters the visible
storage list locally. It does not query the server or imply compatibility
or capacity; live ACL/backend and physical Android acceptance remain open.

[Backup comparison scan completeness and route scope](369-fix-backup-comparison-scan-scope.md) distinguish
uncertain scan coverage from complete results and stop stale review reads.
Synthetic fixtures do not replace live storage and ACL testing.

[Incidents History Last observed filtering](370-implementation-incidents-history-last-observed.md) uses local history.
No new server read or change to current incidents or notification counts
is introduced. Physical Android accessibility acceptance remains open.

[Offline QEMU viewport controls](371-validation-qemu-fixture-zoom.md) use only synthetic output in the
opt-in debug preview. This does not enable live console transport or input.

[Restore-plan source archive revalidation](373-fix-restore-plan-source-revalidation.md) keeps incomplete,
malformed, and changed archive evidence from confirming the source, while
destination findings stay separate. Synthetic GET-only fixtures do not
establish live restore, archive integrity, or PVE ACL acceptance.

[Saved guest view name search](374-implementation-saved-guest-view-name-search.md) narrows the current profile's saved
views locally without querying the server. Physical Android accessibility
remains unverified.

[Offline console interruption and restart](375-validation-qemu-fixture-interruption.md) uses synthetic
output in the default-off debug preview. This adds no live session,
transport, or guest input.

[Selected datastore sync-job status](pbs-sync-job-status.md) uses one scoped
PBS 4.2 read for both directions. Synthetic tests cover exact request and row
scope, duplicate IDs beyond the display cap, permission denial, qualified
status, local filters, late replies and 320dp/200% text. A reported result
does not verify replication, backup integrity, or restore readiness. Live PBS
permissions and physical Android acceptance remain open.

[Sanitized task handoff](396-implementation-sanitized-task-handoff.md)
exposes the current inspection's typed observations in a reviewable summary.
Synthetic tests check exact preview/copy, no extra reads, privacy, stale
scope and clipboard acknowledgements. Raw task logs are not exported.

[PBS datastore storage metrics](pbs-datastore-storage-metrics.md) exercise one
selected datastore status read, typed local/S3 evidence, redacted and invalid
capacity, permission denial, stale/lifecycle handling and 320dp/200% text.
No datastore quota, bucket capacity, or live readiness claim.

[Maintenance destination worksheet](397-implementation-maintenance-destination-worksheet.md)
groups the current visible plan's exact nominations and follow-ups. Synthetic
tests exercise ambiguous identities, stale scope and callbacks, no new reads,
Back, and 320dp/200% text. It does not schedule or move workloads.

[Reported PBS snapshot contents](398-implementation-pbs-reported-contents.md)
use the existing scoped snapshot response with no additional read. Synthetic
checks cover conflicting identities, truncated-tail duplicates, bounded and
sanitized archive evidence, collapsed layout, 320dp/200% text and expired
callbacks. No manifest, archive verification or restore claim.

[Local incident evidence](403-implementation-local-incident-evidence.md)
compares already-loaded scoped data without adding a request. Synthetic tests
cover UTC recovery-point lookup, disputed timestamps, and same-node worker
interval overlap, with incomplete evidence and stale scope handled separately.
Neither feature proves backup integrity or identifies an incident's cause.

[Backup and storage comparisons](404-implementation-backup-storage-comparisons.md)
reuse accepted reports without new requests. Synthetic checks cover identity,
coverage, stale scope, and mobile navigation; these comparisons are not
retention, capacity, or migration validation.

[Watch Brief inventory lists](405-implementation-watch-brief-inventory-lists.md)
extend the list styling without changing inventory, guest actions, or network
requests. Synthetic checks cover light/dark scope, narrow and large-text
navigation, controls, and separation of cached evidence and live inventory.

[Incident history and reported PBS prune rules](406-implementation-incident-history-and-pbs-prune-rules.md)
use existing evidence without new requests. Synthetic checks cover repeated
Earlier observations, a true recurrence, history caps and persistence, and
reported, omitted and invalid settings for a scoped visible prune job.

[Worker results and restore-test coverage](407-implementation-worker-results-and-restore-test-coverage.md)
exercise bounded current observations, privacy and stale view retirement in
synthetic fixtures, without executing operations or verifying archive contents.

[Watch Brief rollout](408-implementation-watch-brief-rollout.md) applies
one visual system to production routes and inherited controls. Synthetic
checks cover theme modes, narrow screens, large text, workflow controls,
confirmation boundaries and route scope. They do not establish physical
Android accessibility or live server acceptance.

[Node CPU and PBS evidence](409-implementation-cpu-and-pbs-evidence.md):
focused fixtures cover missing or disputed inputs, strict sample spacing,
already-loaded read reuse, stale UI actions, and compact large-text routes.
No live-server, archive recovery, or device acceptance is implied.

[Incident and backup observations](410-implementation-incident-and-backup-observations.md):
synthetic fixtures cover exact timelines and identities, observation expiry,
partial backup reports, zero extra reads, and narrow large-text layouts.
They do not establish live server or device acceptance.
