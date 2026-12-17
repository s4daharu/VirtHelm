# Retained-hold fault evidence and remaining acceptance

A shared synthetic scenario now tests a committed reservation whose
acknowledgement is lost before a credential or binding change. The original
hold must remain closed, including if another observation is temporarily
unavailable. The [fixture notes](retained-operation-hold-contract.md) explain
the different Dart and Linux SQLite test models. A shared expected outcome
does not define a shared wire format or production storage semantics.

The next accepted scope is not a restore against a live installation.
Guarded restore review needs one approved, disposable QEMU-capable
Proxmox lab, a synthetic immutable source, restricted lab-only access and
isolated scratch target. A supervised synthetic write, if separately
authorized, must distinguish a retained reservation, a matching worker
outcome and an independently observed stopped target. A failure or
unavailable observation must not release the hold.

The retained-installation path also needs controlled Android runtime
evidence for the exact candidate and an independent decision on trusted
enrollment, rotation, removal and state loss. It does not address hostile
whole-state rollback without a separate freshness authority. The
[offline record checker](controlled-restore-lab-record.md) only validates
structure against reviewed scope and cannot certify the observations.
See the [operator workflow ledger](381-operator-workflow-readiness.md)
for the unchanged production gate.

No adapter, command, restore execution, retry, automatic release or
settlement is enabled by this checkpoint.
