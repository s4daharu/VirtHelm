# VirtHelm — Flutter/Dart Android client for Proxmox VE

VirtHelm 0.1.295 [rechecks the selected archive in read-only restore planning](docs/373-fix-restore-plan-source-revalidation.md)
and [searches saved guest views by name](docs/374-implementation-saved-guest-view-name-search.md). The [offline console
preview](docs/375-validation-qemu-fixture-interruption.md) now exercises interruption and restart with synthetic
output only. Live restore and console access remain disabled.

VirtHelm 0.1.294 [flags incomplete backup comparisons](docs/369-fix-backup-comparison-scan-scope.md) and
stops remaining reads when you leave the review. It also adds a [Last observed
filter for Incidents History](docs/370-implementation-incidents-history-last-observed.md). The [offline QEMU demo](docs/371-validation-qemu-fixture-zoom.md)
adds Fit and 2× pan controls; live console access is still disabled.

VirtHelm 0.1.293 [keeps snapshot rollback and deletion confirmation current](docs/365-fix-snapshot-rollback-delete-review.md),
[finds displayed Backup Server job namespaces](docs/366-implementation-pbs-job-namespace-search.md), and
[filters the current storage list by reported content](docs/367-implementation-storage-reported-content.md).
These changes add no API routes. Live console, terminal, bulk execution and
device acceptance gates are unchanged.

VirtHelm 0.1.292 [cancels snapshot creation when its review is no longer current](docs/361-fix-snapshot-create-review-scope.md)
and lets you [clear individual active Tasks filters](docs/363-implementation-task-filter-removal.md) without
resetting the rest. It also [keeps Backup Server browsing within the visible datastore](docs/362-fix-pbs-content-datastore-scope.md).
The existing live console, terminal, bulk execution, and device acceptance
gates are unchanged.

VirtHelm 0.1.291 adds [reported disk media](docs/357-implementation-node-disk-media.md) without querying SMART,
[read-only PBS prune job summaries](docs/358-implementation-pbs-prune-job-summaries.md), and
[full-template-clone readiness before typed approval](docs/359-implementation-template-clone-readiness.md).
The [terminal text preview](docs/355-validation-guest-terminal-text-preview.md) runs only in the opt-in offline debug
target. The [batch-to-journal handoff](docs/356-validation-batch-power-journal-handoff.md) is tested with synthetic
operations only. Neither enables live terminal, bulk writes, or durable app recovery.

VirtHelm 0.1.290 adds [guest firewall summaries](docs/351-implementation-guest-firewall-rule-summaries.md),
[PBS verification job summaries](docs/352-implementation-pbs-verification-job-summaries.md), and
[QEMU/LXC snapshot creation readiness](docs/353-implementation-snapshot-create-readiness.md).
The [offline console demo](docs/349-validation-qemu-console-demo.md) is a separate opt-in
debug target, and the [anchored recovery journal](docs/350-validation-guest-power-anchored-disk-fixture.md)
is a local test fixture. Neither enables a live console or bulk execution.

VirtHelm 0.1.289 adds separate [Datacenter firewall summaries](docs/345-implementation-datacenter-firewall-rule-summaries.md),
[PBS datastore garbage collection status](docs/346-implementation-pbs-garbage-collection-status.md),
and [QEMU/LXC pre-approval creation checks](docs/347-implementation-create-readiness.md).
The [offline QEMU viewer](docs/343-validation-qemu-fixture-viewer.md) and
[guest-power restart journal](docs/344-validation-guest-power-recovery-journal.md)
are fixture-only; they do not enable a live console, bulk writes, or durable
app recovery.

VirtHelm 0.1.288 checks [HA migration placement](docs/337-fix-ha-migration-placement.md)
instead of treating command acceptance as a completed move. Restore planning now
[withdraws stale destination evidence](docs/339-implementation-restore-destination-evidence.md),
and Node Inspect can read [firewall rule summaries](docs/340-implementation-node-firewall-rule-summaries.md).
The [QEMU framebuffer](docs/338-validation-qemu-raw-framebuffer.md) and
[bulk-power runner](docs/341-validation-batch-power-execution-fixture.md) advance
through offline fixtures only. Live console, batch execution and restore
execution remain disabled.

VirtHelm 0.1.287 adds [global resource search](docs/327-implementation-global-inventory-search.md),
[operator-reported restore tests](docs/328-implementation-restore-test-reports.md),
and [filtering loaded PBS verification results](docs/332-implementation-pbs-verification-filter.md).
The [power review](docs/330-implementation-guest-power-checks.md) can check each
selected guest without submitting commands, and [migration review](docs/333-implementation-guest-migration-preview.md)
shows proposed-target evidence before confirmation. Offline fixtures advance
[QEMU console setup](docs/335-validation-qemu-console-exchange.md),
[guest terminal](docs/331-validation-guest-terminal-fixture.md), and
[per-guest task reconciliation](docs/334-implementation-guest-power-outcomes.md).
Live consoles, terminal, bulk submission and restore remain disabled.

VirtHelm 0.1.286 adds [favorite nodes](docs/324-implementation-node-favorites.md)
and [recent resources](docs/325-implementation-recent-resources.md) on Home, plus
an opt-in [Android home-screen summary](docs/323-implementation-android-health-widget.md).
Server setup includes [private network and VPN guidance](docs/326-implementation-vpn-guidance.md).
New enrollment for the [OS-backed app-lock preview](docs/322-implementation-android-app-lock-preview.md)
requires an explicitly flagged build. Standard builds honor existing locks.

VirtHelm 0.1.285 adds [one-tap task state filters and contextual counts](docs/321-implementation-task-summary-state-shortcuts.md).

VirtHelm 0.1.284 [filters recent tasks by exact operation](docs/320-implementation-task-operation-filter.md), separate from text search.

VirtHelm 0.1.283 [filters recent tasks by start time](docs/319-implementation-task-start-time-filter.md) without another Proxmox request.

VirtHelm 0.1.282 adds a [credential-safe PVE sign-in lab probe](docs/318-validation-pve-ticket-lab-probe.md). It does not enable sign-in in the app.

VirtHelm 0.1.281 adds an [offline sign-in attempt guard](docs/317-validation-pve-ticket-attempt-lifecycle.md) that rejects stale or repeated PVE ticket replies. Live sign-in remains disabled.

VirtHelm 0.1.280 adds a [local validation foundation for PVE ticket replies](docs/316-validation-pve-ticket-reply-contract.md). Ticket login and console are still disabled.

VirtHelm 0.1.279 [keeps the guest deletion review usable on narrow screens at large text sizes](docs/315-fix-guest-deletion-review-accessibility.md).

VirtHelm 0.1.278 [checks prerelease candidate identity](docs/314-validation-prerelease-identity.md)
before reusing a release tag and supports exact Git-bound acceptance records
for workflow reruns. The physical Android, PVE/PBS and independent review
gates are still open.

VirtHelm 0.1.277 distinguishes unusable Backup Server replies from valid empty
lists and adds a [separate PBS acceptance lane](docs/278-release-acceptance-handoff.md#3a-confirm-the-read-only-backup-server-preview-separately).
No live or device acceptance is claimed.

VirtHelm 0.1.176 [rejects unusable CPU and storage readings in scheduled Android alerts](docs/219-fix-scheduled-threshold-samples.md).

VirtHelm 0.1.175 [ignores unusable CPU and storage alert samples](docs/218-fix-foreground-threshold-samples.md).

VirtHelm 0.1.174 [refreshes after returning during a slow read](docs/217-fix-resume-refresh-followup.md).

VirtHelm 0.1.173 [keeps foreground alerts open](docs/216-fix-foreground-alert-evidence.md) when a delayed reading is no longer current.

VirtHelm 0.1.172 shows [reported snapshot verification in the Backup Server browser](docs/215-implementation-pbs-verification-report.md).

VirtHelm 0.1.171 adds [read-only guest filesystem usage](docs/214-implementation-guest-filesystems.md) for running VMs.

VirtHelm 0.1.170 adds [offline guest power acceptance checks](docs/213-validation-guest-power-acceptance.md) for task completion, timeouts, and changed guest state.

VirtHelm 0.1.169 [re-masks revealed token secrets](docs/212-implementation-connection-input-privacy.md) when the app loses focus.

VirtHelm 0.1.168 adds a [local filter in the Backup Server browser](docs/211-implementation-pbs-local-filter.md).

VirtHelm 0.1.167 adds a [signed APK executable inventory](docs/210-validation-apk-component-inventory.md) for comparing release binaries.

VirtHelm 0.1.166 [clears outdated guest permission hints](docs/209-fix-guest-permission-freshness.md) when the connection or inventory changes.

VirtHelm 0.1.165 [clears stale guest configuration](docs/208-fix-guest-configuration-freshness.md) when the session or inventory changes.

VirtHelm 0.1.164 adds a [reproducible Flutter dependency inventory](docs/207-validation-flutter-dependency-inventory.md) for release review.

VirtHelm 0.1.163 adds [offline PVE/PBS isolation checks](docs/206-validation-cross-service-isolation.md) for overlapping IDs and independent sessions.

VirtHelm 0.1.162 lets you [go back during slow PBS reads](docs/205-fix-pbs-pending-navigation.md) without disconnecting.

VirtHelm 0.1.161 adds [read-only node clock and time-zone readings](docs/204-implementation-node-clock.md) under Node → Inspect.

VirtHelm 0.1.160 adds [repeatable frame timing reports](docs/203-validation-guest-frame-reports.md) for the 200-guest Android benchmark.

VirtHelm 0.1.159 [marks recent server tasks as out of date](docs/202-fix-recent-task-history-freshness.md) when a refresh is interrupted.

VirtHelm 0.1.158 adds [offline acceptance tests](docs/201-validation-synthetic-inventory-acceptance.md) for inventory, restricted visibility and profile switching.

VirtHelm 0.1.157 adds [reported guest firewall settings](docs/200-implementation-guest-firewall.md) for VMs and containers, without changing rules.

VirtHelm 0.1.152 adds a separate [200-guest Android performance benchmark](docs/195-implementation-guest-benchmark.md) that needs no Proxmox server or credentials.

VirtHelm 0.1.151 adds [read-only guest volumes](docs/194-implementation-storage-guest-volumes.md) for the selected storage, with reported sizes kept separate from used space.

VirtHelm 0.1.150 lets you [copy one reported guest IP address](docs/193-implementation-copy-guest-ip.md), without copying its prefix or guest details.

VirtHelm 0.1.149 [plots history by elapsed time](docs/192-implementation-elapsed-history.md), so missing guest, node, and storage readings no longer look like a continuous trend.

VirtHelm 0.1.148 adds [read-only installer media browsing](docs/191-implementation-storage-installer-media.md) for ISO images and container templates on the selected storage.

VirtHelm 0.1.138 adds [Android screen capture protection and a device unlock test](docs/181-implementation-local-security-foundation.md). Automatic app lock is not enabled.

VirtHelm 0.1.137 adds a [read-only PBS browser preview](docs/180-implementation-pbs-browser-preview.md) with a separate, session-only connection and scoped datastore, namespace, group and snapshot browsing.

VirtHelm 0.1.136 adds [read-only LXC guest IP addresses](docs/179-implementation-lxc-guest-network.md) through the Proxmox container API, without requiring an agent or host shell.

VirtHelm 0.1.135 adds [read-only QEMU guest IP addresses](docs/178-implementation-qemu-guest-network.md). Read reported IPv4/IPv6 addresses from one running VM without opening a console.

VirtHelm 0.1.134 adds [read-only task audit correlation](docs/176-implementation-task-audit-correlation.md). See when a recent Proxmox task matches an operation tracked in this session, and compare outcomes, actor and UTC timestamps.

The [ProxMobo feature comparison](docs/177-plan-proxmobo-feature-parity.md) prioritizes guest IP addresses, read-only PBS, and Android app lock/widgets, with console and terminal work subject to security review.

VirtHelm 0.1.133 shows [maintenance](docs/175-implementation-node-maintenance-review.md) and [SDN](docs/172-implementation-sdn-inventory.md) evidence as each read finishes. Maintenance timestamps are shown in UTC.

VirtHelm 0.1.132 adds a [read-only node maintenance review](docs/175-implementation-node-maintenance-review.md) for cluster quorum, visible workloads and HA request flags.

VirtHelm 0.1.131 adds [read-only ZFS pool health and raw capacity](docs/174-implementation-zfs-pools.md) on the selected Proxmox node.

VirtHelm 0.1.114 adds [read-only cached Guest and Node details](docs/157-implementation-offline-resource-details.md) for opted-in connections. Open last-observed identities and workload context without live requests or new cached data.

VirtHelm 0.1.113 clarifies [Storage history coverage](docs/156-implementation-mobile-storage-history.md). See which samples could be plotted, and keep open data tables scoped to the current storage and connection.

VirtHelm 0.1.112 improves [Node history comparison](docs/155-implementation-mobile-node-comparison.md). Find a peer by name and see matched CPU and memory readings beside both node identities.

VirtHelm 0.1.111 improves [Guest history comparison](docs/154-implementation-mobile-guest-comparison.md). Find peers by name, VMID or node and see both identities beside their matched readings.

VirtHelm 0.1.110 clarifies [Guest Metrics and I/O readings](docs/153-implementation-mobile-guest-observations.md). History shows sample coverage; byte totals distinguish zero from missing values and identify last-observed data.

VirtHelm 0.1.109 clarifies [Guest Access permission reports](docs/152-implementation-mobile-guest-access.md). See which reviewed privileges Proxmox reported, what may be missing, and filter to reported privileges without another request.

VirtHelm 0.1.108 adds [local search for reviewed guest configuration](docs/151-implementation-mobile-guest-configuration.md). Find fields by name or value and see what was withheld without leaving the read-only screen.

VirtHelm 0.1.107 adds a [Guest Recovery section picker](docs/150-implementation-mobile-guest-recovery.md). Jump directly to snapshots, backup archives and restore planning, or backup evidence.

VirtHelm 0.1.106 separates [Guest overview readings](docs/149-implementation-mobile-guest-overview.md) from action availability. Guest identity, the age and coverage of readings, and long pool and tag names are easier to scan.

VirtHelm 0.1.105 improves [Saved guest views](docs/148-implementation-mobile-saved-guest-views.md): review the filters in a view before applying it, and explicitly confirm a replacement or removal.

VirtHelm 0.1.104 shows [applied Guest filters](docs/147-implementation-mobile-live-guest-filters.md) on the list. Clear one filter without losing the others, and see when a selected node, tag or pool is absent from the loaded snapshot.

VirtHelm 0.1.103 improves [cached Guests browsing](docs/146-implementation-mobile-cached-guests.md): filter cached VMs, containers and templates without changing the live Guests search.

VirtHelm 0.1.102 improves the [connection switcher](docs/145-implementation-mobile-connection-switcher.md): find saved connections by name or address and see exact endpoints and TLS status before switching.

VirtHelm 0.1.101 clarifies [Home inventory status](docs/144-implementation-mobile-home-status.md): one observation card explains what the app knows, and counts match the snapshot being shown.

VirtHelm 0.1.100 improves the [Home Capacity review](docs/143-implementation-mobile-capacity-review.md): readings come first, and measured, missing, and capped coverage stay explicit.

VirtHelm 0.1.99 refines the [Home workload preview](docs/142-implementation-mobile-home-workloads.md): three actual workloads, favorites first, with templates still available in Guests and cached entries visibly read-only.

VirtHelm 0.1.98 adds [searchable node browsing](docs/141-implementation-mobile-node-browser.md): Home surfaces up to three nodes with non-online states first, and Browse nodes keeps names, metrics, and cached status readable at large text.

VirtHelm 0.1.97 adds [searchable storage browsing](docs/140-implementation-mobile-storage-browser.md): Home previews three entries, while Browse storage shows the full per-node list and flags incomplete or last-observed data.

VirtHelm 0.1.96 improves [connection setup](docs/139-implementation-mobile-connection-setup.md): the next action stays in reach, and server identity, token authentication and inventory permissions are reported separately.

VirtHelm 0.1.95 simplifies [incident and task review](docs/138-implementation-mobile-triage-filters.md): expandable task filters, a searchable node picker, and a working exit from notification-focused incidents.

VirtHelm 0.1.94 improves [saved connections](docs/137-implementation-mobile-saved-connections.md): the active connection is first, routine actions are easier to find, and a server response without TLS verification is labeled accurately.

VirtHelm 0.1.93 improves [Scheduled checks](docs/136-implementation-mobile-scheduled-checks.md): run evidence comes first, and saved rules are counted and applied for the connection being configured.

VirtHelm 0.1.92 improves [alert-rule editing](docs/135-implementation-mobile-alert-rules.md): clearer trigger and recovery sections, preserved saved values, and editing for targets missing from the current overview.

VirtHelm 0.1.91 improves [node and storage detail navigation](docs/134-implementation-mobile-infrastructure-details.md) at large text and shows the last capacity observation next to storage history.

VirtHelm 0.1.90 improves [mobile provisioning](docs/133-implementation-mobile-provisioning.md): grouped fields, a review button that stays in reach, and clearer summaries of what will be created or cloned.

VirtHelm 0.1.89 updates [read-only restore planning](docs/132-implementation-mobile-restore-planning.md): source and destination are easier to review, and preflight results appear beside the selected archive. Restore execution is still unavailable.

VirtHelm 0.1.88 improves [guest backup review](docs/131-implementation-mobile-backup-review.md): see the guest and backup destination before submitting, and reopen the review if the inventory or available storage changes.

VirtHelm 0.1.87 reorganizes Settings into focused screens for appearance, Home refresh, notifications and offline data, with connection management still one tap away. See the [mobile Settings redesign](docs/130-implementation-mobile-settings.md).

VirtHelm 0.1.86 makes task details easier to read on phones: log paging stays within reach, technical IDs stay collapsed until needed, and the incident inbox names the active filters. See the [task review redesign](docs/129-implementation-mobile-task-review.md).

VirtHelm 0.1.83 speeds up search in large guest inventories and adds searchable node, tag and pool pickers when the filter lists are long. See the [large guest inventory milestone](docs/126-implementation-large-guest-inventory.md).

VirtHelm 0.1.82 reflows guest action controls at large text and shows the current blocker in one pinned notice. See the [guest action footer milestone](docs/125-implementation-guest-action-footer.md).

VirtHelm 0.1.81 separates guest browsing, saved views, and VM/container creation on phones. See the [guest browsing milestone](docs/124-implementation-guest-browsing-controls.md).

VirtHelm 0.1.80 adds a direct guest section menu and compacts Home, Storage, Settings, and Connections. See the [compact phone layout milestone](docs/123-implementation-compact-phone-layouts.md).

VirtHelm 0.1.79 makes migration, snapshot and provisioning confirmations easier to read at large text and expires them when the reviewed inventory changes. See the [operation review milestone](docs/122-implementation-operation-review-accessibility.md).

VirtHelm 0.1.78 adds source-level responsive navigation, guest/task browsing and incident evidence help; physical accessibility verification remains open. See the [UI follow-up](docs/121-physical-device-ui-review-2026-11-24.md).

VirtHelm 0.1.77 distinguishes last-observed inventory from network loss and invalidates open power and guest-deletion confirmations when their inventory is no longer safe. See the [physical Android UI review](docs/121-physical-device-ui-review-2026-11-24.md) for verification limits and remaining UI work.

VirtHelm 0.1.76 hardens scheduled-check reconfiguration, node history comparison, and Android prerelease verification. See the [implementation cross-check](docs/120-whole-repository-cross-check-2026-11-24.md) for the fixes and remaining gates.

VirtHelm 0.1.75 extends [bounded guest history comparison across online nodes](docs/119-implementation-cross-node-guest-history-comparison.md) in the same profile for running same-kind guests, with explicit selection and no new endpoint. VirtHelm 0.1.74 is a delivery-maintenance update that pins setup-java 6.3.0 while preserving Java 17 compiler annotations. It adds no app capability. VirtHelm 0.1.73 adds a [bounded same-node guest history comparison](docs/118-implementation-guest-history-comparison.md) for running guests of the same type, using exact matched RRD samples. VirtHelm 0.1.72 adds a [bounded two-node historical utilization comparison](docs/117-implementation-node-history-comparison.md) using exact matched CPU and memory RRD samples and one explicitly requested peer read. VirtHelm 0.1.71 adds a [conditional storage runway scenario](docs/116-implementation-storage-runway-scenario.md) based on two sufficiently consistent observed growth rates in explicitly loaded 24-hour or 7-day storage history. It is not a statistical prediction or an automatic action. VirtHelm 0.1.70 adds a [bounded retrospective storage history review](docs/115-implementation-storage-history-review.md) on the existing Capacity tab. It compares sufficiently covered, fixed-capacity RRD averages without forecasting or new network requests. VirtHelm 0.1.69 adds a bounded local capacity review: Home highlights high node/guest RAM and per-node storage usage from fresh, complete foreground measurements only, without forecasting, new PVE requests, persistence or automatic actions. The 0.1.68 operator-started notification silence remains available.

**Status:** executable Android source with CI-verified debug builds; **not release-certified**.  
**Reviewed:** 2026-11-24 ([0.1.76 implementation cross-check](docs/120-whole-repository-cross-check-2026-11-24.md)). **Platform:** Android phones only.
**Compatibility target:** PVE 9.2 primary / PVE 8.4 regression; live compatibility evidence remains required.

VirtHelm is an independent, unofficial mobile client for user-operated Proxmox VE. The repository contains a working Flutter implementation plus the product/security/release documentation. It has no mandatory vendor cloud backend.

## Implemented now

The current source implements HTTPS-only editable API-token profiles with retained last-observed PVE version metadata, Android secure credential storage, profile isolation, cluster/node/QEMU/LXC inventory, explicit QEMU/LXC template discovery from that live inventory, a guarded full same-node template-clone workflow with typed destination-VMID confirmation and one-shot UPID tracking, a guarded empty-QEMU VM creation workflow with destination-VMID confirmation and one-shot UPID tracking, a guarded unprivileged LXC creation workflow with live `vztmpl`/`rootdir` discovery, typed destination-VMID confirmation and one-shot UPID tracking, guarded same-cluster QEMU/LXC migration with typed source-VMID confirmation, `VM.Migrate`/server preflight and one-shot UPID tracking, guarded stopped-guest QEMU/LXC deletion with named guest + VMID confirmation, `VM.Allocate` preflight and one-shot destroy-task tracking, searchable guests with profile-scoped favorites, named saved views, status/type/node/tag/pool/template filters and selectable sorting, read-only storage overview, locally searchable/filterable recent server tasks with on-demand status and bounded log details, guest CPU/memory/disk/uptime, optional cumulative guest network/disk I/O totals, on-demand 1h/24h/7d average guest and node CPU/memory RRD history, on-demand per-storage used/total capacity history, on-demand QEMU/LXC snapshot inventory with guarded snapshot creation, stopped-only non-RAM rollback and snapshot deletion, guarded one-off QEMU/LXC vzdump backup submission to an active backup-capable storage with guest/storage ACL revalidation, on-demand exact-guest backup archive visibility with QEMU/LXC volume identity filtering, an evidence-limited backup validation confidence card, GET-only same-node alternate-VMID restore planning/conflict preflight for visible archives, and guest-scoped recent Proxmox backup-task outcomes, on-demand allowlisted QEMU/LXC configuration inspection, on-demand exact-guest effective permission hints for the authenticated token, a foreground in-app incident inbox for node-state problems and failed/unknown tasks with session-local acknowledgement, a bounded earlier-signal timeline and bounded profile-scoped read-only occurrence history that excludes task UPIDs/logs, opt-in generic foreground Android incident notifications with profile-scoped quiet hours/cooldown that never suppress in-app health, opt-in WorkManager node-state checks for certificate-verified profiles with >=15-minute inexact cadence plus separately opted-in bounded recent failed-task scanning (up to 20 task rows on at most 16 visible nodes) and scheduled evaluation of enabled node-CPU threshold rules using the same node snapshot plus separately opted-in enabled guest-CPU threshold rules using a bounded guest inventory read, plus separately opted-in scheduled storage-usage threshold rules from read-only per-node storage queries, all with consecutive-sample confirmation, bounded 0–60-minute wall-clock duration windows, and hysteresis, generic-text scheduled notifications, native Keystore-encrypted worker credentials/rule selectors and explicit last-attempt/last-complete evidence, a device-wide hidden-by-default or generic-only secure-lock-screen privacy policy shared by foreground and scheduled incident notifications, a notification deep link that opens the unlocked Incidents destination and, for a single uniquely identifiable foreground occurrence, may focus one exact current incident using only an opaque profile-scoped digest, with the same bounded focus for a single exactly attributable scheduled incident, a shared per-profile native delivery cooldown ledger that deduplicates foreground and scheduled notification delivery across modes, bounded 1–24-hour operator-started maintenance notification silence enforced by that native ledger across both delivery modes, bounded exact cross-mode incident correlation that records only a scheduled-observation timestamp when a current unlocked foreground incident matches profile-scoped native hashes, a separately opted-in 24-hour bounded display-only stale node/guest identity cache that never becomes live inventory or authorizes actions, profile-scoped foreground CPU/storage threshold rules with consecutive-sample confirmation, bounded 0–60-minute wall-clock duration windows and clear hysteresis, and guarded QEMU/LXC start/shutdown/reboot/force-stop actions with live preflight and UPID tracking. Local F11 settings now persist device/light/dark/AMOLED appearance, high-contrast and reduced-motion preferences, optional foreground-only timed read refresh (manual by default), and whether optional node metrics appear on Home. Read-only metric charts expose visible percentage/time axes and an on-demand sample table for non-visual inspection.

Write safety includes exact profile/node/type/VMID identity, fresh clean inventory, single-flight submission, no automatic mutation retry, ambiguous-outcome lockout, bounded task verification, and authoritative refresh after terminal tasks. Transient read-only GET failures use bounded jittered retries; mutation POSTs are never replayed. Redirects and cleartext are blocked. Certificate validation is enabled by default; an explicitly confirmed, saved per-connection insecure option is available for any HTTPS host. It allows server impersonation and token theft, even on a LAN. TLS exceptions remain labeled in the header, connection picker and Settings rather than a persistent banner; guest action confirmations also warn. Android default-network loss pauses polling and disables writes until a fresh authenticated read. See [TLS option](docs/40-profile-tls-option.md).

This is still **not** a production release. Real PVE 8.4/9.2 fixtures, ACL matrices, physical-device TLS/backup/accessibility/performance tests, production signing/device verification, and independent security review remain open. See the [local capacity-review milestone](docs/114-implementation-local-capacity-review.md), the [bounded maintenance notification-silence milestone](docs/113-implementation-maintenance-notification-silence.md), the [bounded same-node incident-context milestone](docs/112-implementation-same-node-incident-context.md), the [bounded wall-clock threshold duration milestone](docs/111-implementation-threshold-duration-windows.md), the [bounded scheduled notification-target milestone](docs/110-implementation-scheduled-notification-targets.md), the [bounded opaque notification-target milestone](docs/109-implementation-notification-incident-targets.md), the [bounded cross-mode incident correlation milestone](docs/108-implementation-cross-mode-incident-correlation.md), the [scheduled storage usage threshold milestone](docs/107-implementation-scheduled-storage-usage-thresholds.md), the [scheduled guest CPU threshold milestone](docs/106-implementation-scheduled-guest-cpu-thresholds.md), the [scheduled node CPU threshold milestone](docs/105-implementation-scheduled-node-cpu-thresholds.md), the [background failed-task checks milestone](docs/104-implementation-background-failed-task-checks.md), the [cross-mode notification deduplication milestone](docs/103-implementation-cross-mode-notification-deduplication.md), the [offline stale-inventory milestone](docs/102-implementation-offline-stale-inventory.md), the [notification incident deep-link milestone](docs/101-implementation-notification-incident-deep-link.md), the [notification lock-screen privacy milestone](docs/100-implementation-notification-lock-screen-privacy.md), the [Android periodic alert-check milestone](docs/99-implementation-android-periodic-alert-checks.md), the [foreground incident notification policy milestone](docs/98-implementation-foreground-alert-notifications.md), the [durable incident history milestone](docs/97-implementation-durable-incident-history.md), the [session-local incident triage milestone](docs/95-implementation-incident-triage.md), the [guarded snapshot lifecycle implementation](docs/94-implementation-guest-snapshot-lifecycle.md), the [restore plan/conflict preflight implementation](docs/92-implementation-restore-plan-preflight.md), the [backup validation confidence implementation](docs/91-implementation-backup-validation-confidence.md), the [exact-guest backup archive visibility implementation](docs/90-implementation-guest-backup-archive-read.md), the [guarded guest backup-start implementation](docs/89-implementation-guest-backup-start.md), the [guarded snapshot creation implementation](docs/88-implementation-guest-snapshot-create.md), the [guarded guest deletion implementation](docs/87-implementation-guest-deletion.md), the [guarded guest migration implementation](docs/86-implementation-guest-migration.md), the [guarded unprivileged LXC create implementation](docs/85-implementation-lxc-create.md), the [guarded empty QEMU create implementation](docs/83-implementation-qemu-create.md), the [guarded template clone implementation](docs/82-implementation-template-clone.md), the [template discovery implementation](docs/81-implementation-template-discovery.md), the [read-only guest configuration implementation](docs/79-implementation-guest-configuration-read.md), the [read-only guest recovery visibility implementation](docs/78-implementation-guest-recovery-readonly.md), the [2026-11-08 whole-repository cross-check](docs/77-whole-repository-cross-check-2026-11-08.md), the [foreground threshold alert rules implementation](docs/65-implementation-foreground-threshold-alert-rules.md), the [foreground incident inbox implementation](docs/64-implementation-alert-incident-inbox.md), the [storage RRD capacity history implementation](docs/63-implementation-storage-rrd-history.md), the [2026-11-06 whole-repository cross-check](docs/62-whole-repository-cross-check-2026-11-06.md), the [node RRD history implementation](docs/61-implementation-node-rrd-history.md), the [tag and pool browsing implementation](docs/60-implementation-tag-pool-browsing.md), the [guest RRD history implementation](docs/59-implementation-guest-rrd-history.md), the [2026-11-05 pre-merge whole-repository audit](docs/58-premerge-whole-repository-audit-2026-11-05.md), [guest I/O counters and session-isolation fix](docs/57-implementation-guest-io-counters.md), and the [F09 task-history filtering increment](docs/56-implementation-f09-task-history-filters.md) and the [F09 task log paging and refresh increment](docs/55-implementation-f09-task-log-pages.md), and the [F12 Android connectivity increment](docs/54-implementation-p0-android-connectivity.md), [F12 offline overview cache](docs/53-implementation-p0-offline-overview.md), [F12 transport-error classification](docs/52-implementation-p0-transport-errors.md), [F09 task detail implementation](docs/51-implementation-p0-task-details.md), [F11 settings implementation](docs/50-implementation-p0-local-preferences.md), [2026-11-04 whole-repository audit](docs/49-whole-repository-audit-2026-11-04.md), [GET retry implementation note](docs/48-implementation-p0-read-retries.md), [server-version implementation note](docs/47-implementation-p0-server-version.md), [profile-editing implementation note](docs/46-implementation-p0-profile-editing.md), and [Definition of Done](docs/19-definition-of-done.md).

## Build and test

The latest M4 recovery increment is [guarded snapshot rollback and deletion](docs/94-implementation-guest-snapshot-lifecycle.md), following [GET-only restore planning/conflict preflight](docs/92-implementation-restore-plan-preflight.md). The [2026-11-11 whole-repository cross-check](docs/93-whole-repository-cross-check-2026-11-11.md) records safety/lifecycle fixes, plan gaps and bounded PVE 9.2.26 GET-only gateway/parser evidence. It does not close PVE 8.4, mutation, restricted-ACL or physical-device gates. Provisioning remains bounded by the [guarded LXC create implementation](docs/85-implementation-lxc-create.md) and [QEMU create safety review](docs/84-qemu-create-branch-cross-check-2026-11-09.md).

Use the pinned Flutter **3.44.4** baseline (also recorded in `app/.flutter-version`) and an Android SDK:

```bash
flutter doctor -v
bash scripts/bootstrap_android.sh
cd app
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos
flutter test --coverage
flutter build apk --debug
```

`scripts/bootstrap_android.sh` generates only the Android runner, applies manifest/Gradle hardening, installs the reviewed VirtHelm adaptive launcher resources and ALERT-009 WorkManager worker, restores the committed dependency lockfile, and resolves with `--enforce-lockfile`. Release signing is intentionally not stored in Git.

### GitHub Actions build resources

Both Android workflows use all CPUs available to the GitHub-hosted runner and enable parallel Gradle tasks and the build cache. `scripts/configure_ci_gradle.py` sizes the Gradle heap to half the runner RAM, the Kotlin heap to one eighth, and metaspace to at most one sixteenth (capped at 1 GiB), leaving headroom for Flutter, native workers, and the OS. It refuses local and self-hosted execution; the generated runner's conservative local resource caps remain unchanged.

Flutter SDK/Pub and Gradle dependency caches reduce repeat downloads. Android CI saves only Gradle modules and wrapper distributions; the release workflow is restore-only. Gradle task outputs, user-home properties, signing material and APKs are not cached. Both workflows stop Gradle daemons even after failure. No speedup benchmark is claimed.

## APK downloads without Actions artifact storage

After **Android CI** succeeds for a push to `main`, **Android split APK prerelease** runs automatically for that exact checked commit. It can also be started manually from Actions on `main`. The signed ARM64/ARMv7 APKs and `SHA256SUMS.txt` are uploaded directly from the build runner to [GitHub Releases](https://github.com/s4daharu/VirtHelm/releases), following NovelBridge's release-asset approach. The run summary includes release and direct download links; release assets are publicly downloadable from the GitHub Releases page.

Neither workflow uploads Actions artifacts. Android CI compiles a debug APK for Android-impacting pushes and PRs but does not retain it. Release publication is automatic only after successful main-branch Android CI (or manual dispatch on `main`) and does not imply production certification.

## Current scope vs roadmap

The implemented slices and M3/M4 foundations do **not** equal the whole premium roadmap. Guest/node CPU-memory and per-storage used/total RRD history now have bounded on-demand slices, ALERT-001 has a foreground-only in-app incident inbox, and ALERT-002/003 add saved foreground CPU/storage thresholds. Broader cross-resource capacity comparisons and richer analytics, causal/cross-resource incident timelines beyond the implemented exact cross-mode match, richer scheduled storage-usage backend/ACL validation, direct automatic resource-page notification navigation, full offline guest/detail cache, richer topology/group views, optional Android wallpaper dynamic color, biometric app lock, ticket/MFA, console, configuration editing, RAM-state/running snapshot rollback, snapshot descriptions/retention/trees, backup scheduling/retention/PBS-backed integrity verification/restore execution, overwrite/cross-node restore and richer restore mapping, saved PBS profiles and advanced PBS/PDM features, privileged/custom-rootfs/networked LXC provisioning, QEMU disk/storage/network/media/cloud-init/pool/HA/start provisioning, linked/cross-node or explicit-storage clone variants, migration storage remapping/local-disk transfer/force/network tuning/bulk or cross-cluster migration, infrastructure mutation, and production-certified distribution remain future/gated work.

The [premium planning catalogue](docs/premium-feature-catalog.csv) is a proposal and verification backlog, not the implementation tracker. Use `PROJECT_STATUS.json` and the [2026-11-24 cross-check](docs/120-whole-repository-cross-check-2026-11-24.md) for implemented scope and remaining gaps.

The [physical Android UI review](docs/121-physical-device-ui-review-2026-11-24.md) records verified on-device observations and priorities for a future UI overhaul.

Read the product baseline in [docs/01-product-requirements.md](docs/01-product-requirements.md), API contract inventory in [docs/05-pve-api-contracts.md](docs/05-pve-api-contracts.md), security model in [docs/07-security-auth.md](docs/07-security-auth.md), test strategy in [docs/10-test-strategy.md](docs/10-test-strategy.md), premium roadmap in [docs/32-delivery-epics-sequencing.md](docs/32-delivery-epics-sequencing.md), and release gates in [docs/33-test-acceptance-release-gates.md](docs/33-test-acceptance-release-gates.md).

## Repository and security

The public repository is `s4daharu/VirtHelm`. Never commit PVE credentials, private CA keys, signing keys, real inventories, or task logs.

No open-source license has been selected yet. Public source visibility does not itself grant permission to reuse, modify, or redistribute the code; add a top-level `LICENSE` when the licensing decision is made. Use a least-privilege PVE API token and a trusted HTTPS certificate over LAN/VPN; do not expose PVE port 8006 publicly as a default access pattern.

VirtHelm is independent software and is **not affiliated with, endorsed by, or officially distributed by Proxmox Server Solutions GmbH**.
