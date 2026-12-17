# VirtHelm offline terminal and guarded readiness checkpoint

| Change | Source scope |
| --- | --- |
| [Passive node disk media](357-implementation-node-disk-media.md) | Allows reported type and bounded HDD nominal rotation from the existing disk list. Type filters are local; no SMART query, disk wake probe, or disk power or repair operation is added. |
| [PBS prune job summaries](358-implementation-pbs-prune-job-summaries.md) | Reads one previously visible datastore's reported prune configuration and outcomes. No prune run, retention edit, or recovery prediction. |
| [Full-template-clone readiness](359-implementation-template-clone-readiness.md) | Uses existing reads to check current source and destination grants and the exact proposed VMID before typed approval. The existing one-shot clone submit still performs independent validation; no reservation or new mutation. |
| [Offline terminal text preview](355-validation-guest-terminal-text-preview.md) | Bounded synthetic text in a separate default-off debug target. No terminal transport, input, shell, profile, or credentials. |
| [Batch-to-journal recovery handoff](356-validation-batch-power-journal-handoff.md) | Synthetic submissions require an acknowledged hold; ambiguous evidence stays held. No app wiring, real batch operation, or durable device recovery. |

The [release acceptance handoff](278-release-acceptance-handoff.md) still
governs live PVE 8.4/9.2, PBS 4.2, physical Android and independent security
acceptance. No live server or physical device was used for this checkpoint.

## Local verification

Pinned Flutter 3.44.4 passed formatting, fatal-info analysis, and all
1,320 runtime tests with coverage on application tree `21ae5caf253415971dcc33dc933b368dc5172704`.
All 6 offline console and terminal preview tests passed with the
fixture flag explicitly enabled. All 100 repository tooling tests, the
three native JVM fixture groups, the generated Android hardening checks,
and the guest inventory benchmark analysis and smoke test passed.

The sequential local ARM64-only 0.1.291 debug APK passed ZIP, signature,
ABI and compiled-manifest verification. The app used the normal
entrypoint with preview flags left off. This does not establish a signed
prerelease, physical-device installation, or live server acceptance.
