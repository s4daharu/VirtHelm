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
