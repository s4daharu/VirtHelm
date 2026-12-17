# Power fence profile binding precursor

This fixture gives the [reserve-only SQLite fence](power-fence-sqlite-fixture.md)
a typed source of its two opaque tags. It does not open the application's
profile or credential files, migrate saved profiles, authenticate a PVE
server, reserve a VMID on a server, confirm a worker, or release a hold.
There is no production app, method channel, export or mutation wiring.

## Tested encoding

- A lower-case canonical RFC-variant random v4 **profile-lifetime UUID** is
  separate from the exact reviewed configuration. The **hold** binds only
  that lifetime and the cluster-wide VMID number *within that saved profile's
  namespace*. Recredentialing, moving a guest, changing its kind, or editing
  that profile's origin/trust cannot produce a new hold for the same VMID.
  Another profile is a different namespace, even with an identical hostname.
- The opaque **configuration** binds that lifetime to the exact configured
  canonical HTTPS origin (literal host and mandatory explicit port), exact
  TLS-policy enum and positive fixture edition. The **target** binds that
  configuration to the exact node, kind, VMID and action. This digest cannot
  prove the same workload incarnation after deletion or replacement. A missing
  edition is unavailable, not clear. A supplied edition is a synthetic observation, not
  an attestation that any credential was stored. Neither output grants an
  operation, even when the TLS enum is strict.
- Input is ASCII, bounded and unambiguously framed: separate versioned MAC
  domains, a domain terminator, big-endian fixed-width UUID/numeric fields,
  length-prefixed strings and fixed non-ordinal enum codes. Only the
  provider's 32-byte MAC output is accepted. Keys stay with the provider; the
  binder takes no token ID or token, retains no profile fields, and performs
  no DNS or network calls. The durable fixture roster contains only its two
  opaque tags.
- Do not squash DNS aliases or policy changes. Noncanonical origins,
  userinfo, implicit ports, paths, Unicode labels, ambiguous numeric-final
  DNS spellings, noncanonical IPv4/IPv6
  strings, IPv6 zones/embedded dotted forms, plus malformed guest or profile
  identities are rejected by this fixture. This is a fail-closed subset, not
  a runtime rewrite of existing profile endpoints.

The Linux runner pins an independent HMAC known-answer vector, exercises
malformed inputs and keyed/identity/configuration separation, then reopens a
**real host SQLite** fixture. The original hold remains present and blocks a
second reservation across the synthetic recredential, policy/origin edit, and
guest move/type scenarios. Existing Linux child-interruption cases still use
the same runner. Run from the repository root:

```sh
bash scripts/test_power_fence_fixture.sh <installed-gradle-distribution>
```

## Before adding a production catalog

1. **Adopt existing profile IDs without renaming them.** Legacy local IDs
   select the current credential and preferences and will never be rewritten
   as UUIDs. An explicit first-use catalog migration would mint a cryptographic
   lifetime UUID once per uniquely validated, reviewed saved record, binding
   the exact source record atomically to the new private catalog. Do not use
   the display name, last observed server version, VMID, token ID, hostname,
   or a duplicate-filtering UI listing as the unique identity authority.
   Enumerate duplicate and malformed raw records before accepting an exact
   migration roster. Interrupted, missing or mismatched catalog/ledger state
   must not initialize on open. Unknown entries are unavailable until a
   deliberately reviewed migration or new-profile provisioning, not minted
   during a lookup in a recovered store. Missing primary, key or anchor, even
   if they are all missing, cannot prove a fresh installation. A future
   implementation needs authenticated prior-initialization evidence and a
   separately authorized fresh provisioning procedure; losing every local
   witness cannot establish that no earlier hold existed.
2. **Separate identity from proof of recredentialing.** Keep the same
   lifetime and its existing holds across profile edits. Any future
   credential/origin/trust change needs a new committed edition; an
   origin/trust digest alone cannot detect token replacement or A→B→A.
   The existing Android credential plugin's write acknowledgement is not an
   atomic proof of both vault and native catalog durability. Preserve an
   explicit unsettled transition through failures and reboot unless a later
   reviewed local storage contract can prove its result. Never derive an
   edition by exporting or hashing credentials. Display-only name/version
   changes must not silently replace the lifetime. A future durable receipt
   must be a typed acknowledgement of the exact expected predecessor,
   successor revision and authenticated successor/canonical-roster digests
   verified against the separately trusted anchor on reopen. Returning
   `Committed` requires that proof; a transaction proven not to commit and an
   unavailable or indeterminate result are distinct. Neither unavailable nor
   merely a transport success may be used as a hold-release acknowledgement.
   No such receipt or migration is implemented here.
3. **Treat deletion and portability separately.** Nothing in the fixture
   removes a hold. A future app adapter may not erase an unresolved hold as
   a side effect of deleting or recreating a profile; define either a blocked
   deletion or a privacy-reviewed local tombstone strategy first. A new
   profile with the same exact origin must not be represented as proof that
   the older reservation is gone. Different aliases and profiles are not a
   proven common cluster; portable settings remain display-only. Never
   export, import or fall back to a reconstructed catalog, hold roster,
   binding tag, key or credential.
4. **Prove the Android runtime separately.** Use an app-private no-backup
   storage directory and an independent, dedicated non-exportable Android
   Keystore HMAC key. Verify effective SQLite durability modes; an
   unsupported API, absent/inaccessible key/database, corruption, malformed
   image, torn bootstrap, failed write, or unknown acknowledgement is
   unavailable. Whole-image rollback to an older genuine database and
   coordinated local state loss are **not** prevented by an HMAC, local
   revision, or SQLite. Physical process-death/power-loss, device transfer,
   restore and OEM/OS behavior, authoritative cluster identity, and an
   independent security review remain separate. Do not use this contract to
   enable restore, bulk actions, live console, or any existing/new writer.
