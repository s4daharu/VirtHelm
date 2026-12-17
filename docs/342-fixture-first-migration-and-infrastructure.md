# VirtHelm HA placement and infrastructure checkpoint

| Change | Source boundary |
| --- | --- |
| [HA migration placement](337-fix-ha-migration-placement.md) | A successful worker proves acceptance only. An exact destination in a fresh post-terminal observation is required to count placement and release the operation hold. No new migration endpoint or mode. |
| [Restore destination evidence](339-implementation-restore-destination-evidence.md) | Locally known conflicts need no request. Stale results are withdrawn and the preview never reserves a target, verifies an archive's contents, or executes a restore. |
| [Node firewall rule summaries](340-implementation-node-firewall-rule-summaries.md) | An explicit, scoped read shows bounded, redacted configuration. No enforcement claim, rule editing or background polling. |
| [Raw QEMU framebuffer](338-validation-qemu-raw-framebuffer.md) | Bounded, revocable in-memory frame decoding through a simulated exchange. No real network or renderer UI. |
| [Bulk action runner](341-validation-batch-power-execution-fixture.md) | Single-use exact confirmation, scoped rechecks and ambiguity handling against a scripted in-memory gateway. No live submit or durable recovery. |

Source work can continue using local fixtures. Remaining components
include console and terminal transport, console UI, production batch
orchestration and recovery, and an independently reviewed restore
execution path. Neither this checkpoint nor a passing APK build
satisfies the [live, device, and security release gates](278-release-acceptance-handoff.md).

## Local verification

Pinned Flutter 3.44.4 passed fatal-info analysis and all 1,197 tests
with coverage. The 100 repository tooling tests, generated Android
runner checks, three native JVM fixture groups, and guest-inventory
benchmark analysis and smoke test passed. The version 0.1.288
ARM64-only debug APK passed signature, ABI, and compiled-manifest
checks. No live PVE/PBS server or physical device was tested.
