#!/usr/bin/env python3
"""Check a sanitized controlled-restore lab record, offline and without approval."""

import argparse
import json
from pathlib import Path
import re
import sys

from check_acceptance_record import (
    COMMIT, SHA256, STATUSES, TAG, RecordError, _git_candidate, _index_proofs, _read_json,
)


SCOPE = "isolated_qemu_9_2_alternate_vmid_v1"
CASE_IDS = (
    "source_unchanged", "durable_reserve", "one_submission", "worker_result",
    "stopped_isolated_target", "durable_reopen", "android_runtime",
)
REASONS = {
    "NOT_AUTHORIZED", "AUTHORITY_NOT_REVIEWED", "DEVICE_MISSING",
    "LAB_UNAVAILABLE", "UNSUPPORTED_TUPLE", "ACL_DENIED",
    "OBSERVATION_INCOMPLETE", "OBSERVATION_CONTRADICTED", "INTERRUPTED",
}
PACKAGE_NAMES = {
    "pve-manager", "qemu-server", "libpve-storage-perl",
    "libpve-common-perl", "libpve-guest-common-perl",
}
VERSION = re.compile(r"(?:0|[1-9][0-9]{0,3})(?:\.(?:0|[1-9][0-9]{0,3})){2}(?:-[1-9][0-9]{0,4})?")
MANAGER_92 = re.compile(r"9\.2\.(?:0|[1-9][0-9]{0,3})(?:-[1-9][0-9]{0,4})?")
REFERENCE = re.compile(r"ref-(?!0{32}$)[0-9a-f]{32}")
CANDIDATE_FIELDS = ("abi", "version_code", "apk_sha256", "signer_sha256", "manifest_sha256")
PROOF_FIELDS = {
    "schema_version", "application_policy", "file", "package", "version_name",
    *CANDIDATE_FIELDS,
}
DEPENDENCIES = {
    "durable_reserve": ("android_runtime",),
    "durable_reopen": ("durable_reserve", "android_runtime"),
    "one_submission": ("durable_reserve",),
    "worker_result": ("one_submission",),
    "stopped_isolated_target": ("worker_result",),
}


def _shape(value, keys):
    return isinstance(value, dict) and value.keys() == set(keys)


def _matches(pattern, value):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _exact_facts(facts, expected):
    return _shape(facts, expected) and all(
        type(facts[key]) is type(value) and facts[key] == value
        for key, value in expected.items()
    )


def _reject_numeric(_):
    raise RecordError("Unsupported numeric value in lab JSON")


def _lab_integer(raw):
    if len(raw.removeprefix("-")) > 10:
        _reject_numeric(raw)
    return int(raw)


def _read_lab_json(path):
    return _read_json(
        path, parse_int=_lab_integer, parse_float=_reject_numeric,
        parse_constant=_reject_numeric,
    )


def _validate_scope(scope, candidate):
    if not _shape(scope, ("scope", "approval_ref", "lab_run_ref", "source_sha256",
                          "candidate", "packages")):
        raise RecordError("Invalid approved scope schema")
    if (
        scope["scope"] != SCOPE
        or not _matches(REFERENCE, scope["approval_ref"])
        or not _matches(REFERENCE, scope["lab_run_ref"])
        or scope["approval_ref"] == scope["lab_run_ref"]
        or not _matches(SHA256, scope["source_sha256"])
        or scope["source_sha256"] == "0" * 64
        or not _exact_facts(scope["candidate"], candidate)
    ):
        raise RecordError("Scope does not bind the expected candidate and opaque lab identities")
    packages = scope["packages"]
    if (
        not _shape(packages, PACKAGE_NAMES)
        or not _matches(MANAGER_92, packages["pve-manager"])
        or not all(_matches(VERSION, version) for version in packages.values())
    ):
        raise RecordError("Scope needs the full exact PVE 9.2 lab package tuple")


def _validate_pass(case, facts, source, apk_digest):
    expected = {
        "source_unchanged": {
            "before_sha256": source, "after_sha256": source, "read_only_source": True,
        },
        "durable_reserve": {"committed_before_dispatch": True},
        "one_submission": {"attempts": 1, "no_retry": True, "no_cleanup_or_release": True},
        "worker_result": {
            "exact_receipt": True, "process_and_principal_matched": True, "result": "STOPPED_OK",
        },
        "stopped_isolated_target": {
            "read_began_after_worker": True, "independent_complete_inventory": True,
            "exact_unique_stopped_non_template": True, "isolated_scratch": True,
            "no_network_or_autostart": True,
        },
        "durable_reopen": {
            "same_hold_after_interruption": True, "no_new_permit": True,
        },
    }
    if case == "android_runtime":
        valid = (
            _shape(facts, ("physical_device", "api_level", "apk_sha256"))
            and facts["physical_device"] is True
            and type(facts["api_level"]) is int
            and 28 <= facts["api_level"] <= 999
            and facts["apk_sha256"] == apk_digest
        )
    else:
        valid = _exact_facts(facts, expected[case])
    if not valid:
        raise RecordError(f"{case}: positive result lacks matching typed observations")


def check_restore_lab_record(commit, tag, proof, approved_scope, record, *, git_repo):
    """Compare private caller-supplied statements; neither approve nor attest them."""
    tag_match = TAG.fullmatch(tag) if isinstance(tag, str) else None
    if not _matches(COMMIT, commit) or tag_match is None or git_repo is None:
        raise RecordError("Use the full candidate SHA, exact prerelease tag and trusted local clone")
    if not _shape(proof, PROOF_FIELDS) or type(proof["schema_version"]) is not int:
        raise RecordError("APK proof must have the exact verifier schema")
    artifacts = _index_proofs([proof], tag_match.group(1))
    if proof["file"] != f"VirtHelm-v{tag_match.group(1)}-{proof['abi']}.apk":
        raise RecordError("APK proof must identify the canonical verifier filename")
    _git_candidate(git_repo, commit, tag, tag_match, artifacts)
    candidate = {
        "app_commit": commit, "release_tag": tag,
        **{field: proof[field] for field in CANDIDATE_FIELDS},
    }
    _validate_scope(approved_scope, candidate)
    if (
        not _shape(record, ("schema_version", "approved_scope", "results"))
        or type(record["schema_version"]) is not int
        or record["schema_version"] != 1
        or not isinstance(record["results"], list)
        or len(record["results"]) != len(CASE_IDS)
    ):
        raise RecordError("Record needs exactly one explicit result for every lab case")
    scope = record["approved_scope"]
    _validate_scope(scope, candidate)
    if scope != approved_scope:
        raise RecordError("Record differs from the independently supplied scope")

    results = {}
    seen_refs = {scope["approval_ref"], scope["lab_run_ref"]}
    for row in record["results"]:
        if not isinstance(row, dict):
            raise RecordError("Each case must be an exact object")
        case, status = row.get("case"), row.get("status")
        if (
            case not in CASE_IDS or case in results
            or not isinstance(status, str) or status not in STATUSES
        ):
            raise RecordError("Invalid or duplicate case or outcome")
        base = {"case", "status"}
        keys = {
            "NOT_RUN": base,
            "BLOCKED": base | {"reason"},
            "INCONCLUSIVE": base | {"reason"},
            "FAIL": base | {"reason", "evidence_ref"},
            "PASS": base | {"facts", "evidence_ref"},
        }
        if not _shape(row, keys[status]):
            raise RecordError(f"{case}: unsupported or absent result fields")
        if "reason" in row and (
            not isinstance(row["reason"], str) or row["reason"] not in REASONS
        ):
            raise RecordError(f"{case}: use a fixed reason code")
        if "evidence_ref" in row:
            ref = row["evidence_ref"]
            if not _matches(REFERENCE, ref) or ref in seen_refs:
                raise RecordError(f"{case}: requires its own opaque evidence reference")
            seen_refs.add(ref)
        if status == "PASS":
            _validate_pass(case, row["facts"], scope["source_sha256"], proof["apk_sha256"])
        results[case] = status

    for case, required in DEPENDENCIES.items():
        if results[case] == "PASS" and any(results[item] != "PASS" for item in required):
            raise RecordError(f"{case}: prerequisite observations are not reported as passed")
    return {
        "scope": SCOPE,
        "cases": [{"case": case, "status": results[case]} for case in CASE_IDS],
        "observation_verified": False,
        "release_approval": False,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--git-repo", required=True, type=Path)
    parser.add_argument("--apk-proof", required=True, type=Path)
    parser.add_argument("--approved-scope", required=True, type=Path)
    parser.add_argument("--record", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        report = check_restore_lab_record(
            args.commit, args.tag, _read_lab_json(args.apk_proof),
            _read_lab_json(args.approved_scope), _read_lab_json(args.record),
            git_repo=args.git_repo,
        )
    except RecordError as exc:
        print(f"Lab record rejected: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
