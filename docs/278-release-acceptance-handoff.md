# VirtHelm release acceptance handoff

Use this checklist to close the open gates in the [acceptance
matrix](33-test-acceptance-release-gates.md) for a specific prerelease.
A signed APK and passing CI identify the build to test; they do not
replace independent Android, live Proxmox or security evidence. There
are no recorded passes in this checklist.

## 1. Prepare two separate test environments

- **Android:** one supported phone for installation, upgrade, navigation
  and accessibility, plus the agreed midrange reference phone for
  performance. Use test profiles and data. Do not substitute a personal
  production profile for a missing test profile.
- **Proxmox:** isolate two disposable labs, one on exact PVE 8.4.x and one
  on 9.2.x, with synthetic QEMU and LXC guests, distinguishable node and
  storage identities, and separate minimally scoped audit, power and
  denied tokens. Record the actual roles, lab build and topology. Start
  read-only. Do not enable mutations, change quorum, or perform destructive
  tests without a separately approved lab and rollback plan.
- Pin the commit and prerelease tag. [Verify the downloaded
  APK](224-validation-signed-apk-verifier.md); record its digest, signer
  fingerprint, app version, Android build number and ABI. On upgrade,
  record the previous signed version as well. A changed APK needs its
  own artifact record.

## 2. Run the Android checks

| Case | Check | Expected evidence |
| --- | --- | --- |
| AND-H01 | Install the verified split on a clean test phone; upgrade from the preceding compatible signed version on a test profile. | Launch succeeds; test settings and connections are preserved on upgrade; no real credentials are recorded. |
| AND-H02 | On the signed APK, use a narrow layout and large text; traverse Home, Guests, Capacity, Task Details and a guarded review with TalkBack. Cancel the review. | Names and actions are spoken in order; labels, errors and Cancel fit; the review does not submit. Record device, font scale, and steps for any unreadable or unreachable control. |
| AND-H03 | Open a task log and storage details, background/resume, then reopen the task. Separately interrupt network access while a chart is loading. | Expired task details and invalidated history are not restored by late replies; no automatic task/log or history reload. |
| AND-H04 | Opt in to scheduled checks using synthetic data. Observe a permitted notification while locked, then recover from a skipped or delayed check. | Notification is hidden or generic according to policy; requested interval is not shown as a promise. Record actual times and power/permission conditions, or mark inconclusive. |
| AND-H05 | Run the [200-guest benchmark](195-implementation-guest-benchmark.md) with its separate app ID, one warm-up and three recorded runs on the agreed midrange reference phone. | Save trace and frame report references. Record build and raster p95 and compare with agreed targets. Results from a fast phone or a host widget test do not close AC-15. |

## 3. Confirm live read behavior before any separate write review

Repeat the following on **both** PVE versions. For mixed ACLs, compare the
app’s observations against the lab operator’s authoritative view. An
invisible or denied resource is not evidence that it does not exist.

| Case | Check | Expected evidence |
| --- | --- | --- |
| PVE-H01 | Open two test profiles with distinct resources, including an overlapping synthetic VMID. Switch while a read is delayed. | Only the active origin’s resources appear. QEMU/LXC identities, fields and units match the lab observation, not the earlier profile. |
| PVE-H02 | Compare audit, narrowly scoped and denied profiles in Guests, Read access, Storage and Task Details. | Authorized rows match the relevant scope; denied and incomplete evidence is not presented as an empty successful read. No automatic request for additional permissions. |
| PVE-H03 | Revoke the lab token while a detail page is open; reauthenticate through the normal flow. | Old details and permissions no longer count as current. An old result cannot populate the recovered connection. |
| PVE-H04 | Review TLS identity with the lab’s trusted setup and a test endpoint with nonmatching identity. | Default policy fails closed on nonmatching identity. Record whether the explicit exception was exercised separately; do not enable it as a workaround. |
| PVE-H05 | Inspect read-only snapshot, backup, and restore-review screens with limited ACLs. | The displayed target is exact. A visible archive or a completed preflight never claims integrity or recoverability. No restore is sent. |

The read-only lane does **not** satisfy live write gates. For separately
approved write acceptance, reuse the [power matrix](263-validation-guest-power-version-matrix.md)
and [snapshot confirmation criteria](267-validation-snapshot-confirmation.md).
Require independently observed completion, denied paths, uncertainty/no
automatic replay, and target reconciliation on both versions, with an
operator-approved recovery plan. Leave AC-07 bulk execution, restore
execution, console/ticket and privileged infrastructure out of this run
unless their separate gates have been approved. If external review,
hardware, roles or lab topology are missing, record those cases as
blocked, not passed. A successful prerelease does not close independent
security review.

## 4. Record one result per case and environment

Copy the fields below to a private test record. Do not put real hostnames,
tenant or guest identifiers, raw logs, private keys, credentials or
unredacted screenshots in the public repository. Preserve hashes and
sanitized artifacts in the approved QA location.

```yaml
case_id: AND-H02
status: NOT_RUN # NOT_RUN | PASS | FAIL | BLOCKED | INCONCLUSIVE
gate_ref: AC-12 / physical accessibility
app_commit:
release_tag:
apk_sha256:
signer_sha256:
abi:
device_model:
android_version:
pve_build: # required for PVE-Hxx
topology_and_acl: # sanitized, required for PVE-Hxx
date_utc:
observed:
evidence_reference: # sanitized screenshot, trace, or approved private record
reviewer:
next_action:
```

For a pass, describe what was observed and include an evidence reference
for that device or lab, not merely a CI link. A fail should include the
reproduction and whether it blocks the advertised capability. Retest
affected cases on the final candidate and record the exact new artifact
instead of carrying forward a pass automatically. For AND-H01 PASS,
attach the exact [verified upgrade predecessor](294-validation-private-acceptance-record.md#android-install-and-upgrade-baseline) so a clean install alone cannot close the case.

For automated completeness checks on a private copy, use the
[offline record checker](294-validation-private-acceptance-record.md).
It does not submit records or certify their observations.
