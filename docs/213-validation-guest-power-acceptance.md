# Socket-free guest power acceptance

VirtHelm 0.1.170 adds three acceptance tests for existing guest power
behavior. They use the real profile repository, controller and Dio gateway
with a closed list of in-memory routes; no socket, real token, server or
guest is involved. The fake server returns a successful submission response
containing a task ID for the tested shutdown. No production behavior or
permission boundary changes.

```sh
cd app
flutter test --no-pub test/guest_power_acceptance_test.dart
```

| Gate | Evidence from fixtures |
| --- | --- |
| AC-04: accepted is not complete | The HTTP success response with a task ID leaves the operation running. After the task later reports success, the target stays blocked until a new authoritative inventory read completes. |
| AC-05: an ambiguous response is never replayed | One shutdown POST times out. A second attempt in that session is rejected without network traffic. Disposing the controller and opening the saved connection through a fresh instance issues only reads and restores no running command. |
| AC-06: live guest state disagrees | A shutdown shown for a running guest is rejected when current status says stopped, with no POST. |

These are synthetic acceptance checks for one ordinary QEMU action.
They do not establish live 8.4/9.2 compatibility, authorization for LXC
or HA workloads, physical Android process-death resilience, or a
durable operation journal. After an ambiguous response, check server
task history and the actual guest state before deciding to try again.
See [release gates](33-test-acceptance-release-gates.md).
