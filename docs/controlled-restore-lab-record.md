# Check a sanitized controlled restore-lab record

This offline checker describes the first proposed **one disposable PVE 9.2
QEMU lab, one same-node alternate VMID, synthetic file archive, separate
scratch destination** scope. It is not the
[read-only acceptance checklist](278-release-acceptance-handoff.md), a lab
runner, a test APK, a release gate, or permission to run a restore. No real
record or approval is provided.

Before any future experiment, independently review the
[restore source contracts](restore-wire-source-evidence.md),
[disabled interlock](restore-interlock-contract.md), and
[Android fixture limits](power-fence-android-fixture.md). A pinned source
sample is not the installed tuple. Keep the synthetic source archive
immutable and hashed, keep scratch, guest networking and startup isolated,
and never substitute real accounts, backups or workloads. Separately
approve any actual experiment; this checker will not do so.

## Private inputs

Use the externally verified [APK proof](224-validation-signed-apk-verifier.md)
and a trusted, fully available **local** Git clone with the exact tag. The
checker does not reverify the APK's bytes or the actual environment. It
requires three separate JSON inputs: the APK verifier output, an approved
scope prepared independently of the observations, and the sanitized record.
The verifier output must use its exact schema-2 fields and canonical APK
filename, not a path. Inputs reject duplicate keys, non-integer numbers
and out-of-range lengths rather than coercing them.

- Approved scope fields: `scope` = `isolated_qemu_9_2_alternate_vmid_v1`,
  distinct `approval_ref` and `lab_run_ref`, the approved synthetic
  `source_sha256`, `candidate`, and the exact `packages` object.
- `candidate` contains `app_commit`, `release_tag`, `abi`,
  integer `version_code`, `apk_sha256`, `signer_sha256` and
  `manifest_sha256`, matching the verifier metadata and local tagged build.
  `packages` has `pve-manager`, `qemu-server`,
  `libpve-storage-perl`, `libpve-common-perl` and
  `libpve-guest-common-perl`; use exact numeric three-component versions,
  optionally with a numeric package revision. The manager must be 9.2.
- The record contains exactly `schema_version: 1`, `approved_scope`
  (an exact copy), and `results`. Each case below must be present once
  with `case` and an explicit `status`: `NOT_RUN`, `BLOCKED`,
  `INCONCLUSIVE`, `FAIL` or `PASS`. No status is inferred.
- `BLOCKED`, `INCONCLUSIVE` and `FAIL` require a fixed `reason`:
  `NOT_AUTHORIZED`, `AUTHORITY_NOT_REVIEWED`, `DEVICE_MISSING`,
  `LAB_UNAVAILABLE`, `UNSUPPORTED_TUPLE`, `ACL_DENIED`,
  `OBSERVATION_INCOMPLETE`, `OBSERVATION_CONTRADICTED` or `INTERRUPTED`.
  `PASS` and `FAIL` require distinct `evidence_ref` entries;
  `PASS` also requires the exact `facts` below. `NOT_RUN` has no
  additional fields.
- Each reference is `ref-` plus 32 nonzero-as-a-group lowercase hex digits,
  newly allocated for a private evidence reference. Use only relevant
  digests, not hashes of guest IDs, addresses, credentials or task identifiers.
  Do not enter endpoints, secrets, UPIDs, VMIDs, request inputs, logs or
  free text. Extra fields are rejected and caller values are not printed.

## Independent cases

The named flags below are JSON booleans and must be explicitly true
for a reported pass. They index separately reviewed evidence; setting a
flag does not attest any fact.

| Case | Facts for a reported pass |
| --- | --- |
| `source_unchanged` | `before_sha256` and `after_sha256` both equal the approved source digest; `read_only_source`. |
| `durable_reserve` | `committed_before_dispatch`. |
| `one_submission` | Integer `attempts: 1`; `no_retry` and `no_cleanup_or_release`. |
| `worker_result` | `exact_receipt`, `process_and_principal_matched`, `result: STOPPED_OK`. A warning or missing task is not a pass. |
| `stopped_isolated_target` | `read_began_after_worker`, `independent_complete_inventory`, `exact_unique_stopped_non_template`, `isolated_scratch`, `no_network_or_autostart`. |
| `durable_reopen` | `same_hold_after_interruption` and `no_new_permit`. |
| `android_runtime` | `physical_device`, integer `api_level` of at least 28, and `apk_sha256` equal to the exact candidate. Host fixtures, an emulator or a different APK cannot substitute. |

The checker rejects reported durable reserve/reopen passes without a
reported exact Android observation; a guarded submission needs the
reserve, the exact worker needs the submission, and the stopped target
needs the worker plus its own evidence. No positive result implies
archive recovery, boot success, a trusted rollback authority, or permission
to retry, settle, release or clean up. Leave unperformed work as
`NOT_RUN` rather than assuming a pass or claiming release readiness.

```sh
python3 scripts/check_restore_lab_record.py \
  --commit "$EXACT_SHA" --tag "$EXACT_TAG" --git-repo . \
  --apk-proof "$PRIVATE_APK_PROOF" --approved-scope "$PRIVATE_APPROVED_SCOPE" \
  --record "$PRIVATE_SANITIZED_RECORD"
```

Exit zero means structurally valid, even when every case is not run.
The output lists only fixed cases and each reported status;
`observation_verified` and `release_approval` are always false. The
tool has no approval, lab, release or application wiring.
