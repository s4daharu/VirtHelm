# Retained-installation operation hold contract

VirtHelm’s existing in-session power checks do not establish that an
unresolved operation survives a process restart. This dormant coordinator in
`app/lib/core/retained_operation_hold.dart` has **no application call site**.
It has no provider, real enrollment, vault, method channel, endpoint, command,
retry, task poll, release or clear. Its confirmation is only an inert observation
of a local hold. The driver tests inject synthetic storage.

## One deliberately enrolled mutation domain

Start with one elected direct-PVE profile lifetime on an intact retained
installation. The provider must independently authenticate the installation
and elected enrollment, including after reopen. The local alias, origin, TLS
certificate, Proxmox version, node roster and VMID are not stable cluster
identity. No alternate saved profile or alias can act as a second domain.
One unresolved hold conservatively blocks that entire mutation domain; a
new credential edition, configuration, VMID, node or guest kind does not bypass
it. Ordinary read-only inspection need not be disabled.

The exact current foreground review reuses the existing guest, action and
[power evidence model](334-implementation-guest-power-outcomes.md). The trusted
future owner must issue another immutable review after any route, foreground,
auth, configuration or selection change and permanently retire the old
owner. The provider receives only a local compare-and-reserve for one
expected authenticated image and opaque reservation and target tags. Raw
guest fields, origin, task ID and credentials are not stored. Tag generation
and authentication are requirements on a future provider, not results of
validating the tag’s shape in Dart.

## Reserve, independently observe, and keep uncertainty

- Missing, partial, mismatched or corrupt storage, including unknown prior
  initialization, must reopen as unavailable. A provider must not create or
  repair state on lookup. A confirmed empty image is accepted only from the
  exact retained enrollment and does not establish that a server write is safe.
- Claim the one-use exact local permit inside the provider’s serialized
  storage slot immediately before committing. Compare the exact predecessor
  and acknowledge its exact successor after durability. The provider must
  separately reopen authenticated persisted state without reusing the
  writer’s reply or creating missing members. Only the matching image can
  produce an inert proof; that proof does a final independent read and is
  consumed even if its scope or read is no longer valid.
- A rejected permit, lost or inaccurate acknowledgement, scope change or
  failed reopen never permits replay. The same owner never attempts another
  reservation after it has entered the reserve path. After reopening, any
  held image remains blocked; an unavailable image is not treated as empty.
  The coordinator cannot release a hold. A future settlement requires the
  independently bound original worker and a fresh exact target observation,
  not a matching current VMID or a successful worker alone. The existing
  [simulated recovery journal](344-validation-guest-power-recovery-journal.md)
  and [restore rehearsal](377-validation-offline-restore-rehearsal.md)
  cover parts of that evidence, not authority to settle here.

## Decisions required before any real wiring

1. Confirm the initial threat model: process death with an intact retained
   installation is not protection from coordinated authenticated rollback,
   uninstall, old device restore, or total local state loss. A separate
   trusted monotonic authority is required if hostile whole-state rollback is
   in scope. The [host/Android catalogue fixture](power-fence-catalog-initialization-fixture.md)
   and [isolated Android instrumentation](power-fence-android-fixture.md)
   do not provide an independent freshness source.
2. Select who can authorize initial enrollment or recovery after lost
   lineage and how a non-overlapping cluster could be proven. Until then,
   keep missing lineage read-only. Keep the same lifetime across credential
   changes; give a new edition credit only on durable exact credential and
   catalogue evidence. Choose blocked profile removal or a privacy-reviewed
   opaque tombstone. Never export, import, reset or retry past holds by
   treating a new alias, restored backup or token as fresh.
3. A real implementation needs separately reviewed storage/authentication
   boundaries, trustworthy reconciliation and recovery, representative
   Android process-death and device restore tests against the exact signed
   build, approved disposable PVE 8.4/9.2 coverage with scoped identities
   and permissions, and independent security review. See the
   [operator workflow gate](381-operator-workflow-readiness.md) and the
   [release acceptance handoff](278-release-acceptance-handoff.md).
   None of those gates is relaxed by this coordinator.

Host Dart tests cover exact acknowledgement and independent reopen,
one-use local permits, concurrent contention, scope retirement, alias and
credential changes, and rejection of missing or disputed state. They do
not validate Android persistence, power-loss, live PVE or hostile rollback.

## Shared host fault scenarios

The Dart coordinator test and Linux SQLite fence runner both read the
[shared scenario expectations](../app/test/support/retained_hold_scenarios.tsv).
They cover the combination not exercised by independent happy-path rotation
and interruption tests: a local commit with a lost acknowledgement, followed
by a credential binding change, optionally after an unavailable observation.
Neither reports the first write confirmed. Once the same authenticated
storage is available, the original hold remains and the new attempt is
refused.

The rows are test expectations, not a transport or persistence format. The
Dart test drives a synthetic port for the whole elected mutation domain; the
Linux test uses real SQLite and the existing cut after commit for the same
profile lifetime and VMID. The unavailable observation uses a failed reopen
in Dart and a wrong fixture authenticator in Kotlin. These failure models
are not equivalent, and neither test maps the Dart reservation nonce to
a Kotlin hold digest or treats a catalog migration receipt as a reserve
receipt. The corpus adds no app, Android provider, channel, key handling or
wire contract, and is not evidence about real credential rotation, Android
process death, rollback protection or operation readiness.
