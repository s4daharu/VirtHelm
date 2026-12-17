# Premium Quality Engineering, Verification and Release Gates
**Current evidence:** automated Flutter/Android checks, signed Android
prereleases, bounded device UI observations, and
[GET-only PVE 9.2.26 smoke evidence](93-whole-repository-cross-check-2026-11-11.md)
exist. These do not establish full PVE 8.4/9.2 integration, physical-device
release acceptance, independent security review, or production certification.

**Scope cross-check (2026-12-05):** API-token connections and profile
isolation, inventory and history, guarded guest actions, bounded alerts and
offline review are implemented slices. Restore planning and infrastructure
maintenance are evidence-only; provisioning and backup/snapshot operations
are limited to documented workflows. Ticket/MFA, console/SPICE, restore
execution, privileged infrastructure editing, and optional PDM/relay
integration are not implemented. A [session-only PBS browser](180-implementation-pbs-browser-preview.md)
is implemented as a read-only preview; its live PBS and privacy gates remain open. See the [roadmap](32-delivery-epics-sequencing.md)
and [claim-to-source matrix](15-verification-matrix.md) for exact scope.
The disposable dual-version lab, restricted ACL/fault cases, representative
physical Android accessibility/performance, and independent security review
remain acceptance gates.

## Test layers
| Layer | Scope | Release evidence |
|---|---|---|
| Static | formatting, analyzer, secret/license/SBOM scan, hardcoded bypass detection | CI artifact + reviewer |
| Unit | DTOs, timezones, units, permissions, actions, retry, prediction bands | named test suite |
| Contract | sanitized PVE 8.4/9.2, PBS 4.2, PDM 1.1 schema/fixtures | locked versions + captured response hashes |
| Widget/golden | loading, failure, stale, denied, R3 confirmation, a11y, themes | screenshot snapshots |
| Integration | disposable real servers: success/401/403/5xx/TLS/write error | build+test logs with redactions |
| Device | Android API 26+ phones, biometrics, notifications, restore, VPN, WebView | device roster and run ID |
| Security | OWASP MASVS controls, TLS MITM, token/cookie isolation, redaction, root limitations | signed independent review |
| Resilience | process death, stale cache, network switching, multiple cluster identities, mass guest fixtures | measured SLI |
| Disaster recovery | disposable backup verify and restore, partial failure, recovery | operator checklist |
| Release | signed artifact, reproducible SDK/toolchain, Google Play policy review, rollback plan | release manifest |

## Acceptance scenarios
For API-token profiles, AC-01 follows [TLS option](40-profile-tls-option.md). Future certificate-change enrollment and console policies remain separately gated.
**AC-01** Connection refuses invalid TLS/hostname by default; an explicitly confirmed, saved, exact-origin per-profile exception requires persistent warnings. No global bypass or silent fallback is allowed. **AC-02** Token and ticket scoped by profile; switching under 500ms race cannot act on previous site. **AC-03** Correct QEMU/LXC guest identity, VMID, unit conversions and source timestamps. **AC-04** HTTP success with UPID never prematurely shown as task success. **AC-05** Unknown write (timeout/process death) is never auto-retried; user is directed to confirm server-side state. **AC-06** Power action when guest changed node/status triggers revalidation and explicit confirmation. **AC-07** Bulk preflight gives per-guest results and cannot submit unauthorized/unknown targets. **AC-08** Snapshot rollback/delete and backup restore require named target and data-loss warning; no false recoverability claims. **AC-09** Console only through tested ticket/MFA, WebSocket secure origin and reauthentication; token-only mode unavailable. **AC-10** Alert resolved requires valid fresh data, not failed poll. **AC-11** Android background check clearly describes inexact intervals and power constraints. **AC-12** No secret on disk backups, screenshots, log output, redirect URLs, exports or lock-screen alerts. **AC-13** R3/R4 controls behave safely when cluster is not quorate. **AC-14** PVE/PBS/PDM same identifier never mixes origin. **AC-15** 200 guest fixtures remain responsive on agreed midrange Android phone.

The [strict TLS loopback suite](228-validation-strict-tls.md) covers
AC-01's separate trust and hostname failures in desktop Flutter. Physical
Android trust-store settings, certificate lifetime and security review remain
open.

The [synthetic inventory acceptance suite](201-validation-synthetic-inventory-acceptance.md) exercises the API-token part of AC-02 and identity, units and timestamps in AC-03 without a server. Ticket isolation and live contract/ACL gates remain open.
The [mixed-ACL detail matrix](286-validation-mixed-acl-details.md) extends that synthetic evidence to exact guest permissions, storage and task reads, including a delayed read during a profile switch. It does not close PVE-H02 or any live gate.

The [socket-free cross-service suite](206-validation-cross-service-isolation.md) covers the PVE/PBS gateway portion of AC-14. It does not validate live co-hosted services or PDM.

The [foreground alert freshness suite](216-fix-foreground-alert-evidence.md)
checks delayed or interrupted evidence for AC-10. Scheduled and physical
Android acceptance is separate.
The [foreground alert wire matrix](288-validation-foreground-alert-wire.md) additionally exercises bounded HTTP retries, denied storage reads and incident recovery with the real controller and gateway.

The [socket-free QEMU/LXC shutdown matrix](263-validation-guest-power-version-matrix.md)
covers AC-04/05/06 for both synthetic version labels, including a
denied live preflight and relocation while the original preflight is pending.
Live writes, physical Android process death and
backend and ACL differences remain open.

The [synthetic migration matrix](298-validation-migration-wire-acceptance.md)
extends local task tracking, no-replay and state revalidation evidence to
the existing guarded migration. It does not run a live write.

[Backup storage preflight identity](299-fix-backup-preflight-storage-identity.md) rejects duplicated or wrong-node pools without discarding independent valid pools.
[LXC discovery identity](300-fix-lxc-discovery-identity.md) withholds ambiguous pools and template volumes; incomplete discovery cannot authorize creation.
[Synthetic backup lifecycle](301-validation-backup-wire-acceptance.md) checks exact reads, one submission, task reconciliation and no replay. Live backup and recovery gates remain open.
[Clone task identity](302-fix-clone-task-identity.md) tracks only the exact source-scoped worker and checks reservation reconciliation with a synthetic gateway.
[Synthetic stopped-guest removal](303-validation-guest-removal-wire-acceptance.md) checks exact preflight, one request, task reconciliation and no replay. Live destructive acceptance remains separate.
[Synthetic provisioning create lifecycle](304-validation-provisioning-create-wire.md) checks exact discovery, permissions, one request, task reconciliation and no replay. No live provisioning was performed.
[Release NDK preflight](305-fix-release-ndk-preflight.md) makes native tool installation explicit and bounded before signing.
[SDN identity checks](306-fix-sdn-inventory-identity.md) cover disputed and oversized applied and pending responses without changing live acceptance gates.
[Node inventory identity checks](307-fix-node-inventory-identity.md) extend bounded conflict detection to ZFS, disk and interface observations.
[Cluster and HA identity checks](308-fix-cluster-ha-identity.md) also cover disputed quorum, membership and maintenance evidence.
[Ceph scan coverage](309-fix-ceph-inventory-scan-coverage.md) prevents partial traversal from establishing pool or OSD identities.
[Recent-task scan coverage](310-fix-recent-task-scan-coverage.md) excludes conflicting or oversized node results before Tasks, backup or incident evidence uses them.
[Backup reporting scan coverage](311-fix-backup-report-scan-coverage.md) excludes disputed or oversized configuration evidence before showing job and guest summaries.
[Recovery inventory scan coverage](312-fix-recovery-inventory-scan-coverage.md) withholds disputed archives and snapshots without relaxing recovery review gates.
[Guest filesystem identity coverage](313-fix-guest-filesystem-identity-coverage.md) withholds conflicting and oversized mount observations while preserving the explicit read scope.

The [guest power review](197-implementation-guest-power-review.md) covers
local evidence and optional [per-target read-only checks](330-implementation-guest-power-checks.md)
for AC-07. These checks do not prove authority to submit. Live
authorization, execution and reconciliation remain open.

[Local snapshot confirmation checks](267-validation-snapshot-confirmation.md)
cover the snapshot review portion of AC-08 for QEMU and LXC. Backup
restore remains a read-only plan. [Restore preflight evidence](269-fix-restore-preflight-evidence-copy.md)
checks that a complete or blocked result does not imply recoverability.
The [backup foreground scope checks](270-fix-backup-foreground-read-scope.md)
cover interrupted archive and preflight reads. [Restore ACL evidence](279-fix-restore-preflight-acl-evidence.md)
checks denied permission reads and still requires live restricted-ACL
acceptance. No live rollback, deletion or restore was tested.
The [socket-free restore suite](280-validation-restore-read-contract.md) also checks the exact GET-only sequence and denied paths for both guest kinds.
The [socket-free snapshot lifecycle matrix](291-validation-snapshot-wire-acceptance.md) exercises preflight, exact submission and inventory reconciliation without a running server.

[Scheduled check timing](268-fix-scheduled-check-timing-copy.md) adds AC-11
UI evidence for the pre-opt-in warning and the requested interval. Physical
Android scheduling and notification delivery remain unverified.

The [offline signed APK verifier](224-validation-signed-apk-verifier.md)
checks exact downloaded files against trusted digests, the expected
certificate, Android package identity, and native ELF class/machine. It supplements, not replaces,
the hosted build, exact release tag and device gates.

The [compiled APK policy check](237-validation-compiled-apk-policy.md)
provides artifact-side evidence for part of AC-12; it is not a test of
Android backup behavior or network enforcement on a physical device.

## Server lab matrix
PVE 8.4.x and 9.2.x precisely recorded; each single node and multi-node three-node cluster; QEMU (Windows and Linux sample), LXC, HA enabled/disabled, storage local/shared/PBS-backed, Ceph optional sandbox, SDN optional sandbox; roles admin, audit-only, power-only, denied, expired, separated-token and MFA ticket. For version-sensitive 9.2 features specifically test load balancing, HA arm/disarm, custom CPU models and WireGuard/BGP SDN **only on disposable lab**. PBS 4.2/PDM 1.1 separate contract+ACL suites.

The [isolated 200-guest benchmark](195-implementation-guest-benchmark.md)
provides a reproducible trace for AC-15. Run the profile-mode benchmark on
a reference phone and record measured evidence before closing the gate.

## Performance proposed SLOs
- No UI thread jank >100ms p95 in 200-guest test on representative phone (benchmark, then set realistic thresholds).
- 60fps normal scroll target with semantic accessibility modes.
- API polling default capped and paused on invisibility; no unbounded retries.
- Memory/energy and bandwidth measured in profile runs; thresholds decided after baseline.
- Crash-free beta session target >=99.5% **aspirational**, zero R3/R4 unreviewed mutations.
- Auth trust failure and command uncertainty visible within one UI frame after detection.

## Severity and release blocking
P0 Blocker: credential leakage, unapproved/global/silent TLS bypass, wrong-cluster write, accidental delete/restore, impossible-to-recover HA/SDN change, misleading task completion, unknown write auto-retry. The explicit per-profile exception must meet the policy above and undergo security review. P1 Blocker for advertised capability: missing ACL/permission tests, incorrect units/stale states, console broken with supported MFA, localization/accessibility of dangerous action. Lower-priority visual quirks can enter documented bug queue.

Use the [release acceptance handoff](278-release-acceptance-handoff.md) to prepare device and lab runs, record per-case evidence, and keep blocked or inconclusive results distinct from passes.
The [offline record checker](294-validation-private-acceptance-record.md) validates exact candidate bindings and reports missing handoff cases without making any release decision.
AND-H01 PASS also requires separately verified [predecessor metadata](294-validation-private-acceptance-record.md#android-install-and-upgrade-baseline); actual installation and preservation tests remain physical-device work.

## Evidence register entry
```yaml
feature_id: GUEST-POWER
source_api: PVE 9.2.x local API viewer + official link
server_build: exact-build
auth_mode: token-separated
acl_scope: sanitized
device: Android API 35 physical phone
test_ids: [AC-04, AC-05, AC-06]
fixture_sha256: actual-sha
app_commit: actual-sha
result: PASS | FAIL | INCONCLUSIVE
reviewed_at: YYYY-MM-DD
```
Never fill an evidence field with a guessed hash or fabricate “PASS”.
