# Foreground alert recovery over the production read pipeline

The socket-free inventory fixture now seeds a QEMU CPU threshold and a
storage usage threshold in the real profile repository. Both version
labels, 8.4 and 9.2, use the production Dio gateway, controller, rule engine
and incident timeline. The labels do not imply that either live release
was tested.

| Simulated poll | Expected foreground evidence |
| --- | --- |
| CPU and storage exceed threshold | Both rules fire and have open entries in history. |
| Inventory returns HTTP 503 | The bounded GET retries stop; there are no storage or task reads. Both rules and history remain open. |
| CPU omitted; storage reports more used bytes than total | Neither value establishes recovery. Both rules and history remain open. |
| Low CPU; storage returns HTTP 403 | Fresh CPU can clear its live rule. Storage stays active, and the incomplete poll does not close either history entry. |
| Fresh low CPU and storage | Both live rules clear. The complete poll records both original occurrences as no longer observed, not as a verified repair. |

This is additional local AC-10 evidence, not a new alert feature or
permission change. The wire adapter accepts only explicitly expected,
origin-bound GET requests. It sends no network traffic. Live PVE,
physical Android and scheduled WorkManager acceptance remain open.
