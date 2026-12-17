# Check a private acceptance record for an exact prerelease

The offline checker summarizes the [acceptance handoff](278-release-acceptance-handoff.md):
five physical Android cases and five read-only cases on **each** designated
PVE series (8.4 and 9.2). A case on one series never fills the other.
With `--include-pbs`, the checker also includes the five separate PBS 4.2
read-only cases (20 cases total). Without that flag it retains the original
15-case result and rejects PBS rows rather than silently ignoring them.
Absent cases remain NOT_RUN. Ambiguous, duplicate or wrong-candidate rows
are rejected rather than counted as passes.

Run [the signed APK verifier](224-validation-signed-apk-verifier.md) against each
split used and save its schema-2 JSON output privately. Then run:

```sh
python3 scripts/check_acceptance_record.py \
  --commit "$EXACT_SHA" --tag "$EXACT_TAG" --git-repo . \
  --apk-proof arm64-proof.json --record private-acceptance.json
```

Repeat `--apk-proof` to include the other split when needed. With `--git-repo`,
use a trusted clone with the published tag fetched. The checker resolves the
exact tag to the candidate commit (including an annotated tag), reads that
commit's pubspec, and checks each APK proof's version code against the release
run and ABI. Use the full tag including `-attempt-N` for workflow reruns. The
attempt does not change the build number; use the trusted digest for the
specific attempt's asset. Without `--git-repo`, the checker validates the
supplied metadata only and reports `git_candidate_checked: false`; check the
tag independently. In either mode verify the actual APK, checksum manifest
and signer first.

Use a JSON object with `schema_version: 1`, `app_commit`, `release_tag`,
and a `results` array. Each result has:

- `track`: `android`, `pve-8.4`, `pve-9.2`, or, with `--include-pbs`, `pbs-4.2`.
- `case_id`: AND-H01 through AND-H05 for Android, or PVE-H01 through PVE-H05
  for either PVE series; PBS-H01 through PBS-H05 for PBS.
- `status`: NOT_RUN, BLOCKED, INCONCLUSIVE, FAIL or PASS. Supply a private
  `reason` for BLOCKED or INCONCLUSIVE.
- For PASS or FAIL: exact `abi`, `apk_sha256` and numeric `version_code`
  from the relevant proof; `date_utc` (YYYY-MM-DD), `reviewer`, `observed`,
  and an opaque `evidence_id` for the supporting private record.
- For an Android PASS or FAIL: `physical_android: true`, `device_model`, and
  `android_version`. For a PVE PASS or FAIL: `disposable_lab: true`,
  `pve_build` (for example 8.4.2), and sanitized `topology_and_acl`.
- For a PBS PASS or FAIL: `disposable_lab: true`, `pbs_build` (exact 4.2.x),
  sanitized `topology_and_acl`, `physical_android: true`, `device_model`,
  and `android_version`. No case on another track can fill a PBS result.

### Android install and upgrade baseline

A PASS for AND-H01 covers both clean install and in-place upgrade.
In the private row, add an `upgrade_from` object with the preceding
verified split’s `app_commit`, `release_tag`, `abi`, `apk_sha256`, and
integer `version_code`. Add these options to the command above:

```sh
--upgrade-from-commit "$PREVIOUS_EXACT_SHA" --upgrade-from-tag "$PREVIOUS_EXACT_TAG" --upgrade-from-apk-proof previous-arm64-proof.json
```

With `--git-repo`, the predecessor tag must also be present in the trusted
clone. Otherwise verify its tag-to-commit association independently. Use the
verifier output from its actual APK. The predecessor must use the
same ABI and signing certificate, have a distinct digest and have a
strictly lower Android version code. This does not certify that the
upgrade was performed; describe the install and retained test state in
the private observation. If only clean install ran, record INCONCLUSIVE
with a reason. A clean install failure may still be recorded as FAIL
without predecessor evidence.

A lower-code APK is not an in-place rollback plan. A recovery build
requires separate review and a version code above the installed build;
the checker does not install anything or authorize recovery.

The output only includes the public candidate identity, statuses and counts;
it does not echo reviewer, observations or evidence IDs. Keep private
inputs out of the repo. Exit 1 indicates invalid input; exit 2 with
`--require-all-reported-pass` indicates at least one case not reported as
PASS. Otherwise the record is structurally valid.

This does not confirm that the reported tests took place, that the lab or
hardware is suitable, or that permissions, performance, live writes or
independent security review passed. `release_approval` is always false.
No records or passing observations are supplied by this change.

The separate [controlled restore-lab record checker](controlled-restore-lab-record.md)
checks the structure of reported synthetic QEMU lab evidence. It cannot add
a restore case to this read-only handoff or authorize a restore or release.
