# VirtHelm provisioning readiness and offline viewer checkpoint

| Change | Verified source boundary |
| --- | --- |
| [Datacenter firewall summaries](345-implementation-datacenter-firewall-rule-summaries.md) | Separate explicit root-scope GET with redacted configured metadata. No edits, packet-match claims, or live ACL certification. |
| [PBS garbage collection status](346-implementation-pbs-garbage-collection-status.md) | Exact visible datastore, server-reported status and dates, no job start or prune, raw task identifiers or integrity claim. |
| [QEMU and CT creation readiness](347-implementation-create-readiness.md) | Selected destination, rights, cluster VMID, and CT storage/template evidence before confirmation. Does not reserve a VMID or widen the previously guarded submission. |
| [Offline QEMU fixture viewer](343-validation-qemu-fixture-viewer.md) | Synthetic framebuffer pixels in an accessible, revocable viewport. No live route, socket, keyboard or clipboard. |
| [Offline guest-power recovery journal](344-validation-guest-power-recovery-journal.md) | Exact unfinished holds across a simulated reopen, no actual secure-store integration or anti-rollback proof. No replay. |

The [release acceptance handoff](278-release-acceptance-handoff.md) remains
separate from source work. Work can advance without a lab, but these changes
do not certify a real server, live console, write recovery, or physical
Android behavior.

## Local verification

Pinned Flutter 3.44.4 passed formatting, fatal-info analysis, and all
1,238 runtime tests with coverage. All 100 repository tooling checks,
three native JVM fixture groups, and the guest-inventory benchmark
analysis and smoke test passed. The ARM64-only 0.1.289 debug APK passed
signature, ABI, and compiled-manifest checks. No live PVE/PBS server
or physical Android device took part.
