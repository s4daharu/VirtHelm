# Socket-free QEMU and LXC shutdown acceptance matrix

VirtHelm 0.1.220 extends the existing [guest power acceptance suite](213-validation-guest-power-acceptance.md)
from one QEMU version label to QEMU and LXC under both synthetic 8.4
and 9.2 labels. It exercises the actual controller, profile repository,
Dio gateway and response parser. The original 0.1.220 slice did not change production behavior.

| Scenario | QEMU 8.4 | QEMU 9.2 | LXC 8.4 | LXC 9.2 |
| --- | --- | --- | --- | --- |
| Exact shutdown POST and task ID; accepted is not complete; only fresh post-task inventory unlocks | Fixture | Fixture | Fixture | Fixture |
| Ambiguous write stays locked; no automatic replay, including controller reopen | Fixture | Fixture | Fixture | Fixture |
| Current state disagrees with inventory; no submission | Fixture | Fixture | Fixture | Fixture |
| Read preflight returns 403; no submission | Fixture | Fixture | Fixture | Fixture |
| Guest moves to another node while the original live-status read is outstanding; the stale read and a second tap on the old target cannot submit | Fixture (0.1.232) | Fixture (0.1.232) | Fixture (0.1.232) | Fixture (0.1.232) |

The node-move fixture keeps the VMID, kind and reported state identical while
refreshing the inventory with a different node. It verifies that no command is
sent, the old target does not even trigger a second preflight, and the new
target is no longer blocked by the obsolete reservation. No operation or
permission behavior changed.

The synthetic adapter accepts only the expected guest-kind route, task
type, HTTPS origin, fixture token and query shape. It rejects cookies,
CSRF headers and redirect following. The existing mixed-inventory review
also verifies that local review sends no requests.

Run after [bootstrap](../AGENTS.md):

```sh
cd app
flutter test --no-pub test/guest_power_acceptance_test.dart
```

Version labels are test inputs, not captured server replies.
AC-04/05/06 gain local test evidence, not live compatibility, restricted
token ACL behavior, Android process-death evidence, HA acceptance, or a
durable operation journal. No server, real credential or actual power
command was used. Other guest actions, batch execution and release
promotion retain their existing gates.


## Direct single-action receipt and reconciliation

The direct start, shutdown, force-stop and reboot handlers use one
guest-specific worker (`qmstart`/`qmshutdown`/`qmstop`/`qmreboot` for
QEMU and `vzstart`/`vzshutdown`/`vzstop`/`vzreboot` for LXC). The
[8.4 QEMU][power-q84], [9.2 QEMU][power-q92], [8.4 LXC][power-l84] and
[9.2 LXC][power-l92] upstream sources pass the exact VMID and authenticated
principal to the worker. These are independent package-source samples from
the release windows, not installed-package manifests; see the
[version provenance](restore-wire-source-evidence.md).

VirtHelm only tracks a direct submission when the receipt matches the
requested node, worker, decimal VMID and complete API-token principal. It
requires the bounded [8.4][power-upid84]/[9.2][power-upid92] UPID field shape,
including the process-start field's possible ninth hex digit. The
[8.4][power-task84]/[9.2][power-task92] task-status handlers include the full
UPID, node, worker type and ID, and split the principal into user and token
ID. Both must still match; a bare successful HTTP reply or bare `OK` proves
nothing. Warnings, missing results and task-log status sentinels are
unconfirmed, not clean worker failures. They do not trigger another inventory
request. Invalid HTTP success bodies, missing/rejected UPIDs, and obsolete
authentication or foreground observations likewise cannot verify a worker.
Malformed error bodies do not override a server's authentication rejection.
Confirmed failures retain only their classification, not raw worker error text.

A worker reporting `OK` does not unlock an action. The existing inventory
refresh must start after the matching worker becomes terminal and report
one exact, same-node, same-kind, same-name, non-template guest in the expected
running or stopped state, on one exact online node. The worker read and the
observation must belong to the same authenticated foreground session, even
if a refresh later restores authorization. A confirmed worker failure stays
failed and unlocks only once an exact guest's current running/stopped state
is independently known. These
observations do not prove an uptime reset, application readiness, or that
another client did not change or reuse the same identifiers in the meantime.
A rename during the operation requires manual review. If evidence is invalid, contradictory or
interrupted, the outcome stays unknown and the VMID stays held for the
current connection, even if shown under a different node or kind. The hold
is in memory, not crash-durable, and does not coordinate other clients.
Receipts already tracked locally or visible in loaded history before the POST
are rejected without another lookup. Unseen replay cannot be excluded:
history is bounded and there is no server-issued idempotency key. Inspect Proxmox task history and the guest itself before intentionally
reconnecting to take another action. Nothing automatically resubmits.

HA-managed start/stop/shutdown can instead return `hastart` or `hastop`.
The same `hastop` worker can be returned for both stop styles, and the HA
worker is a request for controller convergence, not direct guest completion.
VirtHelm explicitly reports an unverified HA outcome and keeps the hold
rather than interpreting this response as a clean rejection or confirmed
direct success. HA convergence, ACL-filtered cluster evidence and live
8.4/9.2 validation remain separate acceptance gates. No new route, request,
privilege, automatic retry, or enabled action is introduced. On-demand
inspection of an authorized task in server history, including another
operator's task, is read-only. It neither settles nor unlocks a local action.

[power-q84]: https://github.com/proxmox/qemu-server/blob/a411016f58bed68a84a576df5c998a2ed7dcdaa5/PVE/API2/Qemu.pm#L3219-L3577
[power-q92]: https://github.com/proxmox/qemu-server/blob/6785065b3f766f15f6f151af8ec27ec8bb5b07ab/src/PVE/API2/Qemu.pm#L3590-L3984
[power-l84]: https://github.com/proxmox/pve-container/blob/a0a7cec91c6f57c4ca3b6317ff12a15d2c528177/src/PVE/API2/LXC/Status.pm#L155-L511
[power-l92]: https://github.com/proxmox/pve-container/blob/5eb5574ee9158ac40a5230de2cf18d7d6345709f/src/PVE/API2/LXC/Status.pm#L153-L553
[power-upid84]: https://github.com/proxmox/pve-common/blob/91962804ffce2cdb70261f03b2df5c0b7a0a2c4d/src/PVE/Tools.pm#L1179-L1229
[power-upid92]: https://github.com/proxmox/pve-common/blob/24efad6f8bc20dd5bd0fd06cfd9dfadb42248b8a/src/PVE/UPID.pm#L18-L58
[power-task84]: https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/PVE/API2/Tasks.pm#L436-L527
[power-task92]: https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2/Tasks.pm#L454-L544
