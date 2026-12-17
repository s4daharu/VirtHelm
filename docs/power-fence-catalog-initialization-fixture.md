# Authenticated profile-lifetime catalog initialization fixture

This test-only precursor follows the [opaque binding contract](power-fence-profile-binding.md).
It reads only synthetic legacy metadata from its caller. It does not open
VirtHelm settings, inspect a vault or token ID, migrate application files,
resolve a hold, submit a command or establish cluster identity.

## Tested local protocol

1. The disposable Linux harness deliberately creates a virgin witness and a
   known empty SQLite image before migration. It signs the witness with a
   separate fixture key in a distinct file outside SQLite. The virgin witness
   binds the synthetic namespace, the exact authenticated empty image digest
   and the one approved sorted source roster. Inspection never creates either
   store or a first-use permit.
2. A migration requires that exact witness, exact empty primary, an unconsumed
   harness authorization and a full valid roster. An input outside the
   supported historical generated-ID spelling, a duplicate raw ID, edited
   ID/origin/TLS policy, an unsupported exact-origin spelling, or a roster
   over 32 entries is not adopted. The authenticated image records opaque
   legacy and origin/policy tags with distinct random v4 lifetime IDs. It
   contains no legacy ID, hostname, token, guest, VMID, worker or task data.
3. The witness must durably advance to **pending** with an exact receipt before
   SQLite may compare and commit its successor. The receipt identifies the
   namespace, authenticated predecessor digest/revision, successor
   digest/revision, and source-roster digest. The primary goes from revision
   zero to one and uses the existing native SQLite WAL / FULL test backend.
4. The writer rereads the exact new primary and advances the witness from
   pending to **anchored** with the same exact receipt. Returning a typed
   committed result requires separately reopening and validating both views.
   Any ambiguous acknowledgement returns unavailable. A later normal read
   can report committed only if both authenticated stores match exactly; it
   never retries a write, repairs pending state, or restores a virgin witness.
5. Only an explicitly authenticated virgin witness **and its exact empty
   primary** reports uninitialized. An initialized but missing/corrupt primary,
   a missing or forged witness, a mismatched roster or namespace, a pending
   transition, and both artifacts missing are unavailable. None authorizes a
   new catalog. In the test, a previously authentic empty SQLite image
   substituted under an unchanged anchored witness is also unavailable.

The runner reuses [actual Linux SQLite](power-fence-sqlite-fixture.md);
the witness uses separate authenticated host-file state with durable create,
atomic replacement and directory sync. Both are in the same disposable test
host and a common filesystem failure domain. This is not a hardware witness
or a claim of rollback resistance: synchronized replay of both genuine
states, key/authority compromise, and coordinated loss cannot be ruled out.
The fixture cannot prove genuine first use after complete state loss. No
production migration or operation gate consumes these results.

## Verification

From the repository root with the installed Kotlin/Gradle distribution:

```sh
bash scripts/test_power_fence_fixture.sh <installed-gradle-distribution>
```

This also runs exact roster/duplicate checks, roster-change interruption, a
SQLite fault before and after commit, loss before/after witness acknowledgement,
missing/corrupt counterpart rejection, receipt verification after reopen, and
the profile/VMID binding checks using reopened lifetime identities. These
include controlled synthetic store faults, not platform power-loss tests or
Android runtime evidence. The separate [Android instrumentation candidate](power-fence-android-fixture.md)
contains matching platform assertions; its local build is compile-only.

Production credibility still requires a trusted prior-initialization policy,
exact source-profile snapshot attestation and concurrency on Android, a
recognized independent freshness/rollback authority, vetted credential edition
management and separate restore/cluster identity evidence. Nothing here adds
or enables an app writer.
