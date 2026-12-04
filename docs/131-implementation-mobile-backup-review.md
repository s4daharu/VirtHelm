# Mobile guest backup review

VirtHelm 0.1.88 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md)
with the one-off backup workflow in Guest → Recovery → Review backup.

The review starts with the guest name, type, VMID, node, and power state. The
connection and any TLS warning remain visible in the review. The storage
choices are inline instead of in a detached dropdown. A single eligible
destination is shown directly; with multiple destinations, the operator must
select one. Cancel and Start backup remain available while reading the
scrollable review. The distinction between a successful backup task and a
verified, restorable archive is stated before the storage choices.

Only active, enabled backup destinations on the guest node are offered as
before. An inventory replacement, lost storage eligibility, connection change,
or unsafe action state expires the review; the user must reopen it. Submission
rechecks the reviewed state and passes only the chosen storage to the existing
one-shot backup operation. Server preflight, permission checks, task tracking,
archive reads, and restore capabilities are unchanged. No live Proxmox
operation is used for validation.

Local validation with Flutter 3.44.4 passed: 550 Flutter tests with coverage,
24 Python tests, formatting, analysis, dependency lockfile, repository checks,
and generated Android runner hardening. Tests cover the full review at 320 dp
and 200% text, explicit storage selection, one exact submission, stale click
rejection, and scope changes. Physical Android, TalkBack, and live Proxmox
verification remain separate.
