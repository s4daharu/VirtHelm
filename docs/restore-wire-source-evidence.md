# PVE 8.4 and 9.2 restore request and receipt evidence

**Source review and offline fixture only; restore remains disabled.** This narrows the request and
receipt questions left by the [read-only preflight](92-implementation-restore-plan-preflight.md),
[offline rehearsal](377-validation-offline-restore-rehearsal.md) and
[disabled interlock](restore-interlock-contract.md). No PVE/PBS API requests, live accounts, archives or devices were used.

## Version boundary

These are exact **upstream package-source samples around each PVE release**,
not a verified ISO package manifest or an installed dependency set:

| PVE release announcement | Manager source | QEMU restore package source | LXC restore package source |
| --- | --- | --- | --- |
| [8.4, April 2025][release84], Bookworm | [pve-manager 8.4.1][manager84] | [qemu-server 8.3.12][q84log] | [pve-container 5.2.6][l84log] |
| [9.2, May 2026][release92], Trixie | [pve-manager 9.2.0][manager92] | [qemu-server 9.1.15][q92log] | [pve-container 6.1.10][l92log] |

The app's 8.4 acceptance target does not imply vendor support. [Proxmox
announced PVE 8 reached end of life in August 2026][vendor-eol]. The [version
endpoint][version92] reports the **pve-manager** version and revision, not the
restore component versions. The [qemu-server 9.2.26 changelog][q-post] is from
after [PVE 9.3 introduced guest identities][release93]; newer UID-adoption and
identity-override behavior cannot be inferred for PVE 9.2. A live implementation
would need a verified installed package tuple, not just a release string.

## Request evidence

| Aspect | QEMU (both inspected versions) | LXC (both inspected versions) |
| --- | --- | --- |
| Handler | `POST /nodes/{node}/qemu`, with alternate `vmid` and the existing backup volume ID in `archive`. No archive selects guest creation. [8.4][q84create] · [9.2][q92create] | `POST /nodes/{node}/lxc`, with alternate `vmid`, the existing backup volume ID in `ostemplate` and explicit `restore` true. Without restore mode the source is treated as a template. [8.4][l84create] · [9.2][l92create] |
| Destination and bounds | Both limit the archive field to 255 characters and accept a default destination `storage`. Future fixtures must require the exact approved backup volume and destination; no path, stdin, guest/type substitution, or unknown options. | Same 255-character bound on `ostemplate`. Require an explicit destination instead of the server default. Keep mount, credential, and storage overrides out of a first slice. [8.4][l84source] · [9.2][l92source] |
| Overwrite and immediate power | Exclude `force` overwrite. `start` defaults to false and `live-restore` is a separate start path; both must remain off. | Exclude overwrite, start and ignore-unpack-errors. No QEMU live-restore option. Where present, keep `ha-managed` off for both kinds. |

The manager registers separate qemu and lxc subroutes in
[8.4][nodes84] and [9.2][nodes92]. The config helper checks VMID
use while writing the locked config in both [Bookworm][guest84]
and [Trixie][guest92]. That does not reserve it at preflight time
or prove the behavior of concurrent/mixed-version cluster operations.

For a new alternate VMID without a pool fallback, handlers check
`VM.Allocate` on the destination and `Datastore.AllocateSpace` on the
target storage. The `VM.Backup` fallback on an *existing destination*
is an overwrite case, not new-guest authorization. Separately, the
[Bookworm][storage84] and [Trixie][storage92] storage helpers require
source-datastore `Datastore.AllocateSpace` and `VM.Backup` on the source
volume's owning guest on the ordinary scoped alternate-VMID path. Do
not widen permissions to bypass a denial. The current read-only planner
reports those exact ACL observations where supported, but cannot authorize
execution or attest what the worker will accept. QEMU checks archive-derived
bridge and mapping permissions; LXC checks inherited bridges, storage and
privilege mode. The inspected 9.2 LXC worker can require `Sys.Modify` at
root for a new privileged CT. Checks can fail after receipt.
[QEMU 8.4][q84worker] · [QEMU 9.2][q92worker] ·
[LXC 8.4][l84worker] · [LXC 9.2][l92worker]

**Power flags do not isolate a restored guest.** QEMU merges archive-derived
settings not overridden, including potential boot policy and device mappings.
LXC retains settings such as bridge and IP configuration even if `unique`
changes a MAC. Both inspected kinds and versions can create IPAM entries when
`unique` is enabled, before any operator-requested start. Neither retaining
nor changing a MAC establishes IP, firewall, storage, or guest/application
isolation. A restored archive can also still be a template.
[QEMU merge, 8.4][q84merge] · [QEMU merge, 9.2][q92merge] ·
[LXC merge, 8.4][l84merge] · [LXC merge, 9.2][l92merge]

## Receipt evidence and fail-closed validation plan

- The handlers return a worker string. QEMU uses `qmrestore`; LXC uses
  `vzrestore`. Both pass the **target** VMID and authenticated principal.
  The standard JSON formatter wraps the result as `data`. The returned UPID
  identifies an accepted task, not a successful restore.
  [QEMU 8.4][q84receipt] · [QEMU 9.2][q92receipt] ·
  [LXC 8.4][l84receipt] · [LXC 9.2][l92receipt] ·
  [JSON Bookworm][fmt84] · [JSON Trixie][fmt92]
- Future receipt validation must bind bounded input to the original session,
  independently verified cluster, exact node (not URL/alias), expected
  kind-specific worker, decimal target VMID and exact API principal. Both
  UPID decoders have a terminal delimiter and hex fields of 8 digits for
  PID, 8 or 9 for process start, and 8 for start time. Status can split
  user and token ID and allow an auditor to read other principals' tasks;
  readability does not prove ownership. Match the **same** UPID in `GET /nodes/{node}/tasks/{upid}/status`,
  not a recent task inferred from VMID. [Bookworm UPID][upid84] ·
  [Trixie UPID][upid92] · [8.4 status][task84] · [9.2 status][task92]
- Under the proposed policy, only fresh same-receipt terminal `stopped`
  with exact `OK` records task success. Warnings are separate. Unknown,
  malformed, missing, denied or interrupted evidence is not success.
  Observe the matching stopped, non-template target in a complete later
  inventory, separate from task success and from archive integrity, boot or
  application recovery. Failure can leave config, volumes or firewall
  state behind. Never replay or automatically clean up after uncertainty.
  [Task result reader][upidresult] · [8.4 QEMU failure][q84receipt] ·
  [9.2 QEMU failure][q92receipt]

## Remaining gates

1. **Version and exact source.** Record actual installed manager, guest-kind,
   storage and common package versions in each independently approved
   disposable lab. Allowlist tested archive/backend combinations and exact
   archive identity. Exercise wrong kind, changed source, hidden resources
   and source/target ACL denials. No PBS or external backup providers in
   this first validation proposal.
2. **Isolation and capacity.** Prove boot policy, guest identity, IPAM and
   network isolation, managed storage, mount/mapping safety and actual disk
   allocation in ordinary sanitized lab fixtures. A compressed archive
   size or a stopped guest cannot prove these. A future validator must reject
   unreviewed options rather than assume a server default is safe.
3. **Admission and outcome.** Exercise occupied/moving VMIDs, concurrent
   nodes, mismatched node/kind/target/token/time receipts, denied task status,
   session change, interruption after dispatch, warnings and partial cleanup.
   After any possible submission, retain the durable hold. The interlock
   still needs separately reviewed trusted cluster identity, crash-safe
   persistence and independent reconciliation. Absence of a task is not
   permission to replay.

## Fixture-only QEMU argument validation

A socket-free test fixture now compares only the three pre-supplied argument
names and their exact values: `vmid`, `archive` and `storage`. It rejects
duplicates and unknown names, including explicitly false overwrite, startup,
live-restore, HA and address-change options. It accepts only a same-node,
alternate-VMID QEMU `.vma.zst` file-name identity with ordinary directory source
and destination observations. Installing a package or restoring a backup is
not a feature of this fixture. It does not assemble, serialize, log or send a
request, format a route, authorize an operation or change the app.

Two separately modeled preflight objects in the same current synthetic scope
must have increasing sequence numbers and agree on
the exact reviewed archive, its known creation time and positive reported
file size, and the destination. Both must have complete preflight evidence
and report the exact upstream source sample: [manager 9.2.0][manager92],
[qemu-server 9.1.15][q92log], [storage 9.1.5][storage92log],
[common 9.1.12][common92log] and [guest-common 6.0.3][guest92log].
Distinct fixture objects and their sequence do not attest provenance.
These samples are not proven to be an installed combination or compatible
with any deployment. Run the fixture with
`flutter test --no-pub test/restore_qemu_wire_intent_test.dart` from `app/`.

The installed-version, trusted-origin, durable admission, isolation,
capacity and uncertain-outcome gates remain unresolved. The
[disaster recovery plan](26-backup-disaster-recovery-pbs.md) and
[release acceptance limits](278-release-acceptance-handoff.md) still apply.

## Fixture-only QEMU post-dispatch evidence

The existing [offline rehearsal](377-validation-offline-restore-rehearsal.md)
now has one exclusive QEMU branch for this source sample. The caller supplies
only fictional fields. There is no HTTP client, dispatch or task-history
lookup, persisted receipt, cleanup, retry, hold release, or app entry point.

- A one-use rehearsal ticket compares an exact one-member result containing
  the direct [QEMU worker][q92receipt], specifically the full
  [canonical UPID][upid92], target node, alternate VMID and synthetic API
  token principal. The modeled server-time bracket is bounded to 30 seconds.
  The encoded start must be strictly after the pre-submit sample second and no
  later than the receipt sample second. The device wall clock is never used to
  infer a worker's start. Ticket ownership, sequence and the bracket do not
  prove authenticated origin.
- A separately started, same-owner status observation requires exact
  [worker echo][task92], split user and token, integer PID, process start and
  start time corroborating that same UPID. Duplicate, malformed, stale,
  absent or denied information is not a match. Only exact stopped/OK records
  worker-reported OK. [Warnings and unreadable results][upidresult] remain
  distinct, and free-form result text is never retained or returned.
- Worker-reported OK does not confirm the target. A later independently
  started and completed, modeled complete observation may separately report
  one stopped, explicitly non-template QEMU guest on the exact online node.
  An unknown template marker, scope loss, denied/partial rows or competing
  node/VMID claims cannot supply this evidence. A matching target might be
  unrelated or replaced. There is no archive, startup or recovery proof.

Run the observed/denied/stale cases with
`flutter test --no-pub test/restore_rehearsal_test.dart` in `app/`.
This does not close the installed-package, trusted cluster identity,
isolation, capacity or durable interlock gates. A separate design still
must choose a trusted cross-profile/alias identity and independent
prior-initialization/freshness authority, including credential-change and
deletion policy. Android Keystore/SQLite interruption and the actual
disposable PVE worker, task and target behavior need separately authorized
runtime acceptance. A host fixture or signed compile cannot prove either.

[release84]: https://www.proxmox.com/en/about/company-details/press-releases/proxmox-virtual-environment-8-4
[release92]: https://www.proxmox.com/en/about/company-details/press-releases/proxmox-virtual-environment-9-2
[release93]: https://www.proxmox.com/en/about/company-details/press-releases/proxmox-virtual-environment-9-3
[vendor-eol]: https://forum.proxmox.com/threads/proxmox-virtual-environment-9-3-released.187799/
[manager84]: https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/debian/changelog#L1-L12
[manager92]: https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/debian/changelog#L1-L8
[q84log]: https://github.com/proxmox/qemu-server/blob/a411016f58bed68a84a576df5c998a2ed7dcdaa5/debian/changelog
[q92log]: https://github.com/proxmox/qemu-server/blob/6785065b3f766f15f6f151af8ec27ec8bb5b07ab/debian/changelog
[l84log]: https://github.com/proxmox/pve-container/blob/a0a7cec91c6f57c4ca3b6317ff12a15d2c528177/debian/changelog
[l92log]: https://github.com/proxmox/pve-container/blob/5eb5574ee9158ac40a5230de2cf18d7d6345709f/debian/changelog
[q-post]: https://github.com/proxmox/qemu-server/blob/f3896e47bef4c01587ecd38656f1ef22d4d40e3e/debian/changelog
[version92]: https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2.pm#L85-L126
[nodes84]: https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/PVE/API2/Nodes.pm#L113-L121
[nodes92]: https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2/Nodes.pm#L112-L120
[q84create]: https://github.com/proxmox/qemu-server/blob/a411016f58bed68a84a576df5c998a2ed7dcdaa5/PVE/API2/Qemu.pm#L1031-L1097
[q92create]: https://github.com/proxmox/qemu-server/blob/6785065b3f766f15f6f151af8ec27ec8bb5b07ab/src/PVE/API2/Qemu.pm#L1128-L1209
[l84create]: https://github.com/proxmox/pve-container/blob/a0a7cec91c6f57c4ca3b6317ff12a15d2c528177/src/PVE/API2/LXC.pm#L132-L212
[l92create]: https://github.com/proxmox/pve-container/blob/5eb5574ee9158ac40a5230de2cf18d7d6345709f/src/PVE/API2/LXC.pm#L141-L235
[l84source]: https://github.com/proxmox/pve-container/blob/a0a7cec91c6f57c4ca3b6317ff12a15d2c528177/src/PVE/API2/LXC.pm#L292-L330
[l92source]: https://github.com/proxmox/pve-container/blob/5eb5574ee9158ac40a5230de2cf18d7d6345709f/src/PVE/API2/LXC.pm#L321-L356
[guest84]: https://github.com/proxmox/pve-guest-common/blob/58ad1835bf48ac8a62877cc8889c67b49330113f/src/PVE/AbstractConfig.pm#L255-L266
[guest92]: https://github.com/proxmox/pve-guest-common/blob/572ed3533d5ba75e82a5a0e367e2db1aff290c09/src/PVE/AbstractConfig.pm#L255-L270
[storage84]: https://github.com/proxmox/pve-storage/blob/0c6234f0bc9772320786ca7ce5f45018630557de/src/PVE/Storage.pm#L541-L574
[storage92]: https://github.com/proxmox/pve-storage/blob/f7a34eb9e12da52d6ce8a2379702f7a330fe40aa/src/PVE/Storage.pm#L619-L654
[q84worker]: https://github.com/proxmox/qemu-server/blob/a411016f58bed68a84a576df5c998a2ed7dcdaa5/PVE/API2/Qemu.pm#L1149-L1284
[q92worker]: https://github.com/proxmox/qemu-server/blob/6785065b3f766f15f6f151af8ec27ec8bb5b07ab/src/PVE/API2/Qemu.pm#L1267-L1433
[l84worker]: https://github.com/proxmox/pve-container/blob/a0a7cec91c6f57c4ca3b6317ff12a15d2c528177/src/PVE/API2/LXC.pm#L385-L495
[l92worker]: https://github.com/proxmox/pve-container/blob/5eb5574ee9158ac40a5230de2cf18d7d6345709f/src/PVE/API2/LXC.pm#L419-L588
[q84merge]: https://github.com/proxmox/qemu-server/blob/a411016f58bed68a84a576df5c998a2ed7dcdaa5/PVE/QemuServer.pm#L6787-L6890
[q92merge]: https://github.com/proxmox/qemu-server/blob/6785065b3f766f15f6f151af8ec27ec8bb5b07ab/src/PVE/QemuServer.pm#L6643-L6749
[l84merge]: https://github.com/proxmox/pve-container/blob/a0a7cec91c6f57c4ca3b6317ff12a15d2c528177/src/PVE/LXC/Create.pm#L490-L538
[l92merge]: https://github.com/proxmox/pve-container/blob/5eb5574ee9158ac40a5230de2cf18d7d6345709f/src/PVE/LXC/Create.pm#L527-L581
[q84receipt]: https://github.com/proxmox/qemu-server/blob/a411016f58bed68a84a576df5c998a2ed7dcdaa5/PVE/API2/Qemu.pm#L1374-L1424
[q92receipt]: https://github.com/proxmox/qemu-server/blob/6785065b3f766f15f6f151af8ec27ec8bb5b07ab/src/PVE/API2/Qemu.pm#L1540-L1588
[l84receipt]: https://github.com/proxmox/pve-container/blob/a0a7cec91c6f57c4ca3b6317ff12a15d2c528177/src/PVE/API2/LXC.pm#L540-L556
[l92receipt]: https://github.com/proxmox/pve-container/blob/5eb5574ee9158ac40a5230de2cf18d7d6345709f/src/PVE/API2/LXC.pm#L634-L655
[fmt84]: https://github.com/proxmox/pve-http-server/blob/444a9e19f616b49b02238c76d3e5530a9fa27383/src/PVE/APIServer/Formatter/Standard.pm#L14-L64
[fmt92]: https://github.com/proxmox/pve-http-server/blob/5119ff9bec08c69584c0c98bea3edd0098179e5f/src/PVE/APIServer/Formatter/Standard.pm#L14-L66
[upid84]: https://github.com/proxmox/pve-common/blob/91962804ffce2cdb70261f03b2df5c0b7a0a2c4d/src/PVE/Tools.pm#L1179-L1229
[upid92]: https://github.com/proxmox/pve-common/blob/24efad6f8bc20dd5bd0fd06cfd9dfadb42248b8a/src/PVE/UPID.pm#L18-L58
[task84]: https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/PVE/API2/Tasks.pm#L436-L527
[task92]: https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2/Tasks.pm#L454-L544
[upidresult]: https://github.com/proxmox/pve-common/blob/24efad6f8bc20dd5bd0fd06cfd9dfadb42248b8a/src/PVE/UPID.pm#L70-L105

[storage92log]: https://github.com/proxmox/pve-storage/blob/f7a34eb9e12da52d6ce8a2379702f7a330fe40aa/debian/changelog#L1-L6
[common92log]: https://github.com/proxmox/pve-common/blob/24efad6f8bc20dd5bd0fd06cfd9dfadb42248b8a/debian/changelog#L1-L7
[guest92log]: https://github.com/proxmox/pve-guest-common/blob/572ed3533d5ba75e82a5a0e367e2db1aff290c09/debian/changelog#L1-L8
