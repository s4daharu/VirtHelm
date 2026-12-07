#!/usr/bin/env python3
"""Check private QA records against an exact VirtHelm prerelease, offline."""

import argparse
from datetime import date
import json
from pathlib import Path
import re
import sys


CHECKLIST = tuple(
    [("android", f"AND-H{i:02}") for i in range(1, 6)]
    + [(f"pve-{series}", f"PVE-H{i:02}") for series in ("8.4", "9.2") for i in range(1, 6)]
)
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
TAG = re.compile(r"v([0-9]+\.[0-9]+\.[0-9]+)-build-([1-9][0-9]*)")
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


def _read_json(path):
    try:
        with path.open("rb") as handle:
            raw = handle.read(MAX_INPUT_BYTES + 1)
        if len(raw) > MAX_INPUT_BYTES:
            raise RecordError("JSON input exceeds the 256 KiB limit")
        return json.loads(raw.decode("utf-8"), object_pairs_hook=_object)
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
            or code < 1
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
    else:
        series = track.removeprefix("pve-")
        build = re.compile(re.escape(series) + r"\.[0-9]+")
        if (
            row.get("disposable_lab") is not True
            or not _matches(build, row.get("pve_build"))
            or not _present(row.get("topology_and_acl"))
        ):
            raise RecordError("PVE result needs the matching exact lab version and ACL notes")


def check_acceptance(commit, tag, proofs, record):
    """Check structural evidence only; never infer a release approval."""
    tag_match = TAG.fullmatch(tag)
    if not _matches(COMMIT, commit) or tag_match is None:
        raise RecordError("Use the full commit SHA and exact prerelease tag")
    artifacts = _index_proofs(proofs, tag_match.group(1))
    if (
        not isinstance(record, dict)
        or type(record.get("schema_version")) is not int
        or record.get("schema_version") != 1
        or record.get("app_commit") != commit
        or record.get("release_tag") != tag
        or not isinstance(record.get("results"), list)
        or len(record["results"]) > len(CHECKLIST)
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
        if key not in CHECKLIST or key in statuses or status not in STATUSES:
            raise RecordError("Unknown case, status or duplicate case/track")
        try:
            _verify_result(row, track, artifacts)
        except RecordError as exc:
            raise RecordError(f"{track}/{case_id}: {exc}") from exc
        statuses[key] = status

    cases = [
        {"track": track, "case_id": case_id, "status": statuses.get((track, case_id), "NOT_RUN")}
        for track, case_id in CHECKLIST
    ]
    counts = {status: sum(case["status"] == status for case in cases) for status in sorted(STATUSES)}
    return {
        "app_commit": commit,
        "release_tag": tag,
        "scope": "physical_android_and_pve_read_only_handoff",
        "case_counts": counts,
        "cases": cases,
        "all_handoff_cases_reported_pass": counts["PASS"] == len(CHECKLIST),
        "release_approval": False,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--apk-proof", required=True, action="append", type=Path)
    parser.add_argument("--record", required=True, type=Path)
    parser.add_argument("--require-all-reported-pass", action="store_true")
    options = parser.parse_args(argv)
    try:
        if len(options.apk_proof) > len(ABIS):
            raise RecordError("Provide at most one proof per supported ABI")
        result = check_acceptance(
            options.commit,
            options.tag,
            [_read_json(path) for path in options.apk_proof],
            _read_json(options.record),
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
