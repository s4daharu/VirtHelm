#!/usr/bin/env python3
"""Check private QA records against an exact VirtHelm prerelease, offline."""

import argparse
from datetime import date
import json
import os
from pathlib import Path
import re
import subprocess
import sys


CHECKLIST = tuple(
    [("android", f"AND-H{i:02}") for i in range(1, 6)]
    + [(f"pve-{series}", f"PVE-H{i:02}") for series in ("8.4", "9.2") for i in range(1, 6)]
)
PBS_READ_CHECKLIST = tuple(("pbs-4.2", f"PBS-H{i:02}") for i in range(1, 6))
STATUSES = {"NOT_RUN", "BLOCKED", "INCONCLUSIVE", "FAIL", "PASS"}
ABIS = {"arm64-v8a", "armeabi-v7a"}
POLICY_FLAGS = {
    "allow_backup",
    "debuggable",
    "network_security_config_declared",
    "test_only",
    "uses_cleartext_traffic",
}
SHA256 = re.compile(r"[0-9a-f]{64}")
COMMIT = re.compile(r"[0-9a-f]{40}")
TAG = re.compile(
    r"v([0-9]+\.[0-9]+\.[0-9]+)-build-([1-9][0-9]{0,9})"
    r"(?:-attempt-(?:[2-9]|[1-9][0-9]+))?"
)
PUBSPEC_VERSION = re.compile(r"^version:[ \t]*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]{1,10})[ \t]*$", re.M)
# Flutter 3.44.4 adds these to --build-number for release --split-per-abi.
ABI_CODE_OFFSETS = {"armeabi-v7a": 1000, "arm64-v8a": 2000}
MAX_ANDROID_CODE = 2_100_000_000
EVIDENCE_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{1,79}")
MAX_INPUT_BYTES = 256 * 1024


class RecordError(ValueError):
    """The input cannot be used as acceptance evidence."""


def _object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise RecordError("Duplicate field in JSON input")
        result[key] = value
    return result


def _read_json(path, **numeric_hooks):
    try:
        with path.open("rb") as handle:
            raw = handle.read(MAX_INPUT_BYTES + 1)
        if len(raw) > MAX_INPUT_BYTES:
            raise RecordError("JSON input exceeds the 256 KiB limit")
        return json.loads(raw.decode("utf-8"), object_pairs_hook=_object, **numeric_hooks)
    except (OSError, UnicodeError, json.JSONDecodeError, RecursionError) as exc:
        raise RecordError("Could not read a valid UTF-8 JSON input") from exc


def _matches(pattern, value):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _present(value):
    return (
        isinstance(value, str)
        and 0 < len(value.strip()) <= 2000
        and value.strip().lower() not in {"tbd", "todo", "unknown", "n/a", "none", "-"}
    )


def _valid_date(value):
    if not _matches(re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}"), value):
        return False
    try:
        date.fromisoformat(value)
    except ValueError:
        return False
    return True


def _index_proofs(proofs, version):
    result = {}
    for proof in proofs:
        if not isinstance(proof, dict):
            raise RecordError("APK verifier output must be a JSON object")
        abi = proof.get("abi")
        code = proof.get("version_code")
        policy = proof.get("application_policy")
        if (
            not isinstance(abi, str)
            or abi not in ABIS
            or abi in result
            or proof.get("schema_version") != 2
            or proof.get("package") != "com.s4daharu.virthelm"
            or proof.get("version_name") != version
            or type(code) is not int
            or not 1 <= code <= MAX_ANDROID_CODE
            or not _matches(SHA256, proof.get("apk_sha256"))
            or not _matches(SHA256, proof.get("signer_sha256"))
            or not _matches(SHA256, proof.get("manifest_sha256"))
            or not isinstance(policy, dict)
            or policy.keys() != POLICY_FLAGS
            or any(value is not False for value in policy.values())
        ):
            raise RecordError("APK proof is duplicate, malformed or for another release")
        result[abi] = proof
    if not result:
        raise RecordError("Provide at least one schema-2 APK verifier output")
    if (
        len({p["signer_sha256"] for p in result.values()}) != 1
        or len({p["manifest_sha256"] for p in result.values()}) != 1
        or len({p["apk_sha256"] for p in result.values()}) != len(result)
        or len({p["version_code"] for p in result.values()}) != len(result)
    ):
        raise RecordError("APK proofs do not describe distinct splits of one release")
    return result


def _verify_result(row, track, proofs):
    status = row["status"]
    if status not in {"PASS", "FAIL"}:
        if status != "NOT_RUN" and not _present(row.get("reason")):
            raise RecordError("Blocked or inconclusive result needs a reason")
        return

    abi = row.get("abi")
    proof = proofs.get(abi) if isinstance(abi, str) else None
    if (
        proof is None
        or row.get("apk_sha256") != proof["apk_sha256"]
        or type(row.get("version_code")) is not int
        or row["version_code"] != proof["version_code"]
    ):
        raise RecordError("Result does not bind to a supplied APK proof")
    if (
        not _valid_date(row.get("date_utc"))
        or not _present(row.get("reviewer"))
        or not _present(row.get("observed"))
        or not _matches(EVIDENCE_ID, row.get("evidence_id"))
    ):
        raise RecordError("Result needs date, reviewer, observation and an opaque evidence ID")
    if track == "android":
        if row.get("physical_android") is not True or not all(
            _present(row.get(field)) for field in ("device_model", "android_version")
        ):
            raise RecordError("Android result needs a physical device and Android version")
    elif track == "pbs-4.2":
        if (
            row.get("disposable_lab") is not True
            or not _matches(re.compile(r"4\.2\.[0-9]+"), row.get("pbs_build"))
            or not _present(row.get("topology_and_acl"))
        ):
            raise RecordError("PBS result needs an exact 4.2 lab build and ACL notes")
        if row.get("physical_android") is not True or not all(
            _present(row.get(field)) for field in ("device_model", "android_version")
        ):
            raise RecordError("PBS result needs a physical device and Android version")
    else:
        series = track.removeprefix("pve-")
        build = re.compile(re.escape(series) + r"\.[0-9]+")
        if (
            row.get("disposable_lab") is not True
            or not _matches(build, row.get("pve_build"))
            or not _present(row.get("topology_and_acl"))
        ):
            raise RecordError("PVE result needs the matching exact lab version and ACL notes")


def _verify_upgrade(row, candidate, baseline):
    if baseline is None:
        raise RecordError("Install and upgrade pass needs a verified predecessor input")
    commit, tag, previous = baseline
    if (
        previous["abi"] != candidate["abi"]
        or previous["signer_sha256"] != candidate["signer_sha256"]
        or previous["apk_sha256"] == candidate["apk_sha256"]
        or previous["version_code"] >= candidate["version_code"]
    ):
        raise RecordError("Upgrade needs a distinct lower-code APK of the same ABI and signer")
    wanted = {
        "app_commit": commit,
        "release_tag": tag,
        "abi": previous["abi"],
        "apk_sha256": previous["apk_sha256"],
        "version_code": previous["version_code"],
    }
    actual = row.get("upgrade_from")
    if not isinstance(actual, dict) or type(actual.get("version_code")) is not int or actual != wanted:
        raise RecordError("Upgrade result does not bind to the supplied predecessor proof")


def _git_candidate(repo, commit, tag, tag_match, artifacts):
    """Bind the candidate to a fetched local tag without network or working-tree reads."""
    def git(*args):
        return subprocess.run(
            ["git", "--no-replace-objects", "-C", str(repo), *args],
            check=True, capture_output=True, text=True, encoding="utf-8", timeout=15,
            # A partial clone must fail locally, never try a promisor remote.
            env={**os.environ, "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""},
        ).stdout

    try:
        target = git("rev-parse", "--verify", "--end-of-options", f"refs/tags/{tag}^{{commit}}").strip()
    except (OSError, UnicodeError, subprocess.SubprocessError):
        target = None
    if target != commit:
        raise RecordError("Local Git tag does not identify the supplied candidate commit")
    try:
        versions = PUBSPEC_VERSION.findall(git("show", f"{commit}:app/pubspec.yaml"))
    except (OSError, UnicodeError, subprocess.SubprocessError):
        versions = []
    if len(versions) != 1 or versions[0][0] != tag_match.group(1):
        raise RecordError("Tagged pubspec release version does not match the prerelease tag")
    base_code = int(versions[0][1]) + int(tag_match.group(2))
    for abi, proof in artifacts.items():
        if proof["version_code"] != base_code + ABI_CODE_OFFSETS[abi]:
            raise RecordError("APK split code does not match the tagged build")


def check_acceptance(
    commit, tag, proofs, record, *, upgrade_from=None, include_pbs=False, git_repo=None,
):
    """Check structural evidence only; never infer a release approval."""
    checklist = CHECKLIST + PBS_READ_CHECKLIST if include_pbs else CHECKLIST
    tag_match = TAG.fullmatch(tag)
    if not _matches(COMMIT, commit) or tag_match is None:
        raise RecordError("Use the full commit SHA and exact prerelease tag")
    artifacts = _index_proofs(proofs, tag_match.group(1))
    if git_repo is not None:
        _git_candidate(git_repo, commit, tag, tag_match, artifacts)
    baseline = None
    if upgrade_from is not None:
        prior_commit, prior_tag, prior_proof = upgrade_from
        if (
            not _matches(COMMIT, prior_commit)
            or not _matches(TAG, prior_tag)
            or prior_tag == tag
        ):
            raise RecordError("Upgrade needs an exact predecessor commit and a distinct release tag")
        prior_match = TAG.fullmatch(prior_tag)
        previous = _index_proofs([prior_proof], prior_match.group(1))
        if git_repo is not None:
            _git_candidate(git_repo, prior_commit, prior_tag, prior_match, previous)
        baseline = (prior_commit, prior_tag, next(iter(previous.values())))
    if (
        not isinstance(record, dict)
        or type(record.get("schema_version")) is not int
        or record.get("schema_version") != 1
        or record.get("app_commit") != commit
        or record.get("release_tag") != tag
        or not isinstance(record.get("results"), list)
        or len(record["results"]) > len(checklist)
    ):
        raise RecordError("Record schema, candidate commit/tag or result list is invalid")

    statuses = {}
    for row in record["results"]:
        if not isinstance(row, dict):
            raise RecordError("Each result must be an object")
        track, case_id, status = (row.get(k) for k in ("track", "case_id", "status"))
        if not all(isinstance(v, str) for v in (track, case_id, status)):
            raise RecordError("Track, case ID and status must be strings")
        key = track, case_id
        if key not in checklist or key in statuses or status not in STATUSES:
            raise RecordError("Unknown case, status or duplicate case/track")
        try:
            _verify_result(row, track, artifacts)
            if key == ("android", "AND-H01") and status == "PASS":
                _verify_upgrade(row, artifacts[row["abi"]], baseline)
        except RecordError as exc:
            raise RecordError(f"{track}/{case_id}: {exc}") from exc
        statuses[key] = status

    cases = [
        {"track": track, "case_id": case_id, "status": statuses.get((track, case_id), "NOT_RUN")}
        for track, case_id in checklist
    ]
    counts = {status: sum(case["status"] == status for case in cases) for status in sorted(STATUSES)}
    return {
        "app_commit": commit,
        "release_tag": tag,
        "scope": (
            "physical_android_pve_and_pbs_read_only_handoff" if include_pbs
            else "physical_android_and_pve_read_only_handoff"
        ),
        "git_candidate_checked": git_repo is not None,
        "case_counts": counts,
        "cases": cases,
        "all_handoff_cases_reported_pass": counts["PASS"] == len(checklist),
        "release_approval": False,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--apk-proof", required=True, action="append", type=Path)
    parser.add_argument("--record", required=True, type=Path)
    parser.add_argument("--git-repo", type=Path, help="Check exact tags and split codes against a trusted local clone")
    parser.add_argument("--upgrade-from-commit")
    parser.add_argument("--upgrade-from-tag")
    parser.add_argument("--upgrade-from-apk-proof", type=Path)
    parser.add_argument("--include-pbs", action="store_true", help="Include the PBS 4.2 read-only cases")
    parser.add_argument("--require-all-reported-pass", action="store_true")
    options = parser.parse_args(argv)
    try:
        if len(options.apk_proof) > len(ABIS):
            raise RecordError("Provide at most one proof per supported ABI")
        supplied = (options.upgrade_from_commit, options.upgrade_from_tag, options.upgrade_from_apk_proof)
        if any(value is not None for value in supplied) and not all(value is not None for value in supplied):
            raise RecordError("Supply predecessor commit, tag and proof together")
        baseline = None if supplied[2] is None else (supplied[0], supplied[1], _read_json(supplied[2]))
        result = check_acceptance(
            options.commit,
            options.tag,
            [_read_json(path) for path in options.apk_proof],
            _read_json(options.record),
            upgrade_from=baseline,
            include_pbs=options.include_pbs,
            git_repo=options.git_repo,
        )
    except RecordError as exc:
        print(f"Acceptance record rejected: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    if options.require_all_reported_pass and not result["all_handoff_cases_reported_pass"]:
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
