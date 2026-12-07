# Socket-free QEMU and LXC shutdown acceptance matrix

VirtHelm 0.1.220 extends the existing [guest power acceptance suite](213-validation-guest-power-acceptance.md)
from one QEMU version label to QEMU and LXC under both synthetic 8.4
and 9.2 labels. It exercises the actual controller, profile repository,
Dio gateway and response parser. No production behavior changes.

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
