# Fixture-first VirtHelm roadmap checkpoint

Implementation on the established Flutter/Android architecture can
continue without a disposable lab or phone. Each check below separates
source behavior from release acceptance. Use the
[release handoff](278-release-acceptance-handoff.md) for any later live
verification.

| Roadmap slice | Implemented in this checkpoint | Not claimed |
| --- | --- | --- |
| HOME-005 | [Global search](327-implementation-global-inventory-search.md) over the active foreground inventory | Android TalkBack and physical large-inventory performance |
| BKP-009/010 | [Operator-reported restore records](328-implementation-restore-test-reports.md), separate from backup evidence | Archive integrity, actual restore or server verification |
| BKP-012 | [PBS snapshot verification filter](332-implementation-pbs-verification-filter.md) for loaded server-reported statuses | PBS verification jobs, exhaustive inventory, or permission acceptance |
| GUEST-023 | [Explicit read-only per-guest review](330-implementation-guest-power-checks.md) and [offline outcome reconciliation](334-implementation-guest-power-outcomes.md) | Batch submission, live authorization and write recovery |
| GUEST-016 | [Migration preview](333-implementation-guest-migration-preview.md), final revalidation and unsupported-version refusal | HA target placement, storage remapping, and other newly enabled migration modes |
| Console and terminal | [Proxy reply](329-validation-qemu-console-contract.md), [same-authority exchange](335-validation-qemu-console-exchange.md), and [guest-terminal fixtures](331-validation-guest-terminal-fixture.md) | Ticket/MFA transport, credential storage, WebSocket rendering, host shell or production enablement |

Remaining source implementation includes the authenticated console
transport and renderer, guest-only terminal transport, bulk submission
and recovery, HA placement confirmation, richer provisioning and
restore planning, infrastructure views, saved PBS profiles, and PDM.
These can be split into independently reviewed and fixture-tested units
before the respective live, device or independent security gates are met.
A fixture pass cannot supply the missing acceptance evidence or enable a
gated live operation.
