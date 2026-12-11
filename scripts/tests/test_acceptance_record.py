import contextlib
import copy
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "check_acceptance_record.py"
SPEC = importlib.util.spec_from_file_location("check_acceptance_record", SCRIPT)
checker = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(checker)
COMMIT = "a" * 40
TAG = "v0.1.256-build-724"


def proof(abi="arm64-v8a"):
    arm64 = abi == "arm64-v8a"
    return {
        "schema_version": 2,
        "package": "com.s4daharu.virthelm",
        "version_name": "0.1.256",
        "version_code": 2725 if arm64 else 1725,
        "abi": abi,
        "apk_sha256": ("b" if arm64 else "c") * 64,
        "signer_sha256": "d" * 64,
        "manifest_sha256": "e" * 64,
        "application_policy": {flag: False for flag in checker.POLICY_FLAGS},
    }


def result(track="android", case="AND-H01", artifact=None):
    if artifact is None:
        artifact = proof()
    row = {
        "track": track,
        "case_id": case,
        "status": "PASS",
        "abi": artifact["abi"],
        "apk_sha256": artifact["apk_sha256"],
        "version_code": artifact["version_code"],
        "date_utc": "2026-12-07",
        "reviewer": "PRIVATE-REVIEWER",
        "observed": "PRIVATE-OBSERVATION",
        "evidence_id": "PRIVATE-EVIDENCE-035",
    }
    if track == "android":
        row.update(physical_android=True, device_model="PRIVATE-DEVICE", android_version="16")
    else:
        row.update(disposable_lab=True, pve_build=track[4:] + ".2", topology_and_acl="PRIVATE-ACL")
    return row


PRIOR_COMMIT = "7" * 40
PRIOR_TAG = "v0.1.255-build-723"


def previous(abi="arm64-v8a"):
    base = proof(abi)
    return {
        **base,
        "version_name": "0.1.255",
        "version_code": base["version_code"] - 1,
        "apk_sha256": ("1" if abi == "arm64-v8a" else "2") * 64,
        "manifest_sha256": "3" * 64,
    }


def upgrade_row(artifact=None):
    artifact = proof() if artifact is None else artifact
    before = previous(artifact["abi"])
    return {
        **result(artifact=artifact),
        "upgrade_from": {
            "app_commit": PRIOR_COMMIT,
            "release_tag": PRIOR_TAG,
            **{name: before[name] for name in ("abi", "apk_sha256", "version_code")},
        },
    }



def record(*rows):
    return {"schema_version": 1, "app_commit": COMMIT, "release_tag": TAG, "results": list(rows)}


class AcceptanceRecordTest(unittest.TestCase):
    def check(self, *rows):
        return checker.check_acceptance(
            COMMIT, TAG, [proof()], record(*rows),
            upgrade_from=(PRIOR_COMMIT, PRIOR_TAG, previous()),
        )

    def test_workflow_rerun_tag_is_valid_but_noncanonical_attempts_are_not(self):
        for suffix in ("-attempt-2", "-attempt-10"):
            with self.subTest(suffix=suffix):
                tag = TAG + suffix
                checked = checker.check_acceptance(
                    COMMIT, tag, [proof()], {**record(), "release_tag": tag},
                )
                self.assertEqual(checked["release_tag"], tag)
        for suffix in ("-attempt-1", "-attempt-02", "-attempt-0", "-attempt-x"):
            with self.subTest(suffix=suffix), self.assertRaises(checker.RecordError):
                tag = TAG + suffix
                checker.check_acceptance(COMMIT, tag, [proof()], {**record(), "release_tag": tag})

    def test_git_candidate_check_binds_annotated_tag_pubspec_and_both_split_codes(self):
        with tempfile.TemporaryDirectory() as temp:
            repo = Path(temp)
            def git(*args):
                return subprocess.check_output(["git", "-C", temp, *args], text=True).strip()
            git("init", "-q")
            git("config", "user.name", "Acceptance fixture")
            git("config", "user.email", "fixture@example.invalid")
            (repo / "app").mkdir()
            (repo / "app/pubspec.yaml").write_text("name: virthelm\nversion: 0.1.256+1\n")
            git("add", "app/pubspec.yaml")
            git("commit", "-qm", "Release fixture")
            commit = git("rev-parse", "HEAD")
            tag = TAG + "-attempt-2"
            git("tag", "-am", "Rerun", tag)
            git("tag", "v0.1.257-build-724")
            git("commit", "--allow-empty", "-qm", "Later commit")
            not_tagged = git("rev-parse", "HEAD")
            rows = {**record(), "app_commit": commit, "release_tag": tag}
            verified = checker.check_acceptance(
                commit, tag, [proof(), proof("armeabi-v7a")], rows, git_repo=repo,
            )
            self.assertTrue(verified["git_candidate_checked"])
            self.assertFalse(verified["release_approval"])
            with self.assertRaisesRegex(checker.RecordError, "tag does not identify"):
                checker.check_acceptance(not_tagged, tag, [proof()], rows, git_repo=repo)
            with self.assertRaisesRegex(checker.RecordError, "tag does not identify"):
                checker.check_acceptance(commit, TAG, [proof()], rows, git_repo=repo)
            with self.assertRaisesRegex(checker.RecordError, "pubspec release version"):
                checker.check_acceptance(
                    commit, "v0.1.257-build-724", [{**proof(), "version_name": "0.1.257"}],
                    rows, git_repo=repo,
                )
            for abi in ("arm64-v8a", "armeabi-v7a"):
                with self.subTest(abi=abi), self.assertRaisesRegex(checker.RecordError, "split code"):
                    p = proof(abi)
                    checker.check_acceptance(
                        commit, tag, [{**p, "version_code": p["version_code"] + 1}],
                        rows, git_repo=repo,
                    )
            with self.assertRaisesRegex(checker.RecordError, "tag does not identify"):
                checker.check_acceptance(
                    commit, tag, [proof()], rows, git_repo=repo,
                    upgrade_from=(PRIOR_COMMIT, PRIOR_TAG, previous()),
                )

    def test_absent_cases_stay_not_run(self):
        summary = self.check()
        self.assertEqual(summary["case_counts"]["NOT_RUN"], 15)
        self.assertFalse(summary["all_handoff_cases_reported_pass"])
        self.assertFalse(summary["release_approval"])

    def test_both_live_series_are_separate_and_private_data_is_not_echoed(self):
        summary = self.check(result("pve-8.4", "PVE-H02"))
        lookup = {(row["track"], row["case_id"]): row["status"] for row in summary["cases"]}
        self.assertEqual(lookup["pve-8.4", "PVE-H02"], "PASS")
        self.assertEqual(lookup["pve-9.2", "PVE-H02"], "NOT_RUN")
        self.assertNotIn("PRIVATE", json.dumps(summary))

    def test_full_checklist_is_not_a_release_approval(self):
        summary = self.check(*(
            upgrade_row() if case == "AND-H01" else result(track, case)
            for track, case in checker.CHECKLIST
        ))
        self.assertTrue(summary["all_handoff_cases_reported_pass"])
        self.assertEqual(summary["case_counts"]["PASS"], 15)
        self.assertFalse(summary["release_approval"])

    def test_blocked_failed_and_inconclusive_are_not_passes(self):
        summary = self.check(
            {"track": "android", "case_id": "AND-H01", "status": "BLOCKED", "reason": "No device"},
            {**result(case="AND-H02"), "status": "FAIL"},
            {"track": "android", "case_id": "AND-H03", "status": "INCONCLUSIVE", "reason": "No trace"},
        )
        self.assertEqual(summary["case_counts"],
            {"BLOCKED": 1, "FAIL": 1, "INCONCLUSIVE": 1, "NOT_RUN": 12, "PASS": 0})

    def test_unknown_and_duplicate_result_rows_are_rejected(self):
        for rows in (
            [upgrade_row(), upgrade_row()],
            [result(case="AND-H07")],
            [result(track="android", case="PVE-H01")],
            [{**result(), "status": "passed"}],
            [{"track": "android", "case_id": "AND-H01", "status": "BLOCKED"}],
        ):
            with self.subTest(rows=rows), self.assertRaises(checker.RecordError):
                self.check(*rows)

    def test_wrong_artifact_commit_tag_or_metadata_are_rejected(self):
        for change in (
            {"abi": "armeabi-v7a"},
            {"apk_sha256": "f" * 64},
            {"version_code": 2724},
            {"version_code": "2725"},
        ):
            with self.subTest(change=change), self.assertRaises(checker.RecordError):
                self.check({**result(), **change})
        for wrong in ({"app_commit": "b" * 40}, {"release_tag": "v0.1.255-build-723"}):
            with self.subTest(wrong=wrong), self.assertRaises(checker.RecordError):
                checker.check_acceptance(COMMIT, TAG, [proof()], {**record(result()), **wrong})

    def test_missing_physical_and_exact_version_evidence_rejected(self):
        for row in (
            {**result(), "physical_android": False},
            {**result(), "device_model": "tbd"},
            {**result("pve-8.4", "PVE-H01"), "pve_build": "9.2.2"},
            {**result("pve-9.2", "PVE-H01"), "disposable_lab": False},
            {**result("pve-9.2", "PVE-H01"), "pve_build": "9.2"},
            {**result(), "date_utc": "2026-02-31"},
            {**result(), "evidence_id": "https://example.invalid/trace"},
            {**result(), "observed": ""},
        ):
            with self.subTest(row=row), self.assertRaises(checker.RecordError):
                self.check(row)

    def test_proof_must_match_release_identity_and_policy(self):
        initial = proof()
        for change in (
            {"schema_version": 1},
            {"version_name": "0.1.255"},
            {"package": "com.example.other"},
            {"application_policy": {**initial["application_policy"], "debuggable": True}},
            {"application_policy": {**initial["application_policy"], "debuggable": 0}},
        ):
            with self.subTest(change=change), self.assertRaises(checker.RecordError):
                checker.check_acceptance(COMMIT, TAG, [{**initial, **change}], record())

    def test_multiple_splits_require_agreement_and_per_row_binding(self):
        secondary = proof("armeabi-v7a")
        android_row = upgrade_row(artifact=secondary)
        summary = checker.check_acceptance(
            COMMIT, TAG, [proof(), secondary], record(android_row),
            upgrade_from=(PRIOR_COMMIT, PRIOR_TAG, previous("armeabi-v7a")),
        )
        self.assertEqual(summary["case_counts"]["PASS"], 1)
        for change in (
            {"signer_sha256": "f" * 64},
            {"manifest_sha256": "f" * 64},
            {"apk_sha256": proof()["apk_sha256"]},
            {"version_code": proof()["version_code"]},
        ):
            other = copy.deepcopy(secondary)
            other.update(change)
            with self.subTest(change=change), self.assertRaises(checker.RecordError):
                checker.check_acceptance(COMMIT, TAG, [proof(), other], record(android_row))

    def test_install_only_cannot_count_as_upgrade_pass(self):
        with self.assertRaisesRegex(checker.RecordError, "predecessor input"):
            checker.check_acceptance(COMMIT, TAG, [proof()], record(upgrade_row()))
        with self.assertRaisesRegex(checker.RecordError, "bind"):
            self.check(result())
        failed_install = {**result(), "status": "FAIL"}
        self.assertEqual(checker.check_acceptance(
            COMMIT, TAG, [proof()], record(failed_install),
        )["case_counts"]["FAIL"], 1)

    def test_upgrade_rejects_wrong_or_unusable_baseline(self):
        for change in (
            {"signer_sha256": "a" * 64},
            {"apk_sha256": proof()["apk_sha256"]},
            {"version_code": proof()["version_code"]},
            {"version_code": proof()["version_code"] + 1},
        ):
            with self.subTest(change=change), self.assertRaisesRegex(checker.RecordError, "same ABI and signer"):
                checker.check_acceptance(
                    COMMIT, TAG, [proof()], record(upgrade_row()),
                    upgrade_from=(PRIOR_COMMIT, PRIOR_TAG, {**previous(), **change}),
                )
        with self.assertRaisesRegex(checker.RecordError, "same ABI and signer"):
            checker.check_acceptance(
                COMMIT, TAG, [proof()], record(upgrade_row()),
                upgrade_from=(PRIOR_COMMIT, PRIOR_TAG, previous("armeabi-v7a")),
            )
        with self.assertRaisesRegex(checker.RecordError, "distinct release tag"):
            checker.check_acceptance(
                COMMIT, TAG, [proof()], record(upgrade_row()),
                upgrade_from=(PRIOR_COMMIT, TAG, previous()),
            )
        row = upgrade_row()
        row["upgrade_from"]["release_tag"] = "v0.1.255-build-111"
        with self.assertRaisesRegex(checker.RecordError, "bind"):
            self.check(row)

    def test_cli_with_incomplete_record_and_duplicate_key(self):
        with tempfile.TemporaryDirectory() as temp:
            apk = Path(temp) / "apk.json"
            evidence = Path(temp) / "evidence.json"
            apk.write_text(json.dumps(proof()), encoding="utf-8")
            evidence.write_text(json.dumps(record()), encoding="utf-8")
            args = ["--commit", COMMIT, "--tag", TAG, "--apk-proof", str(apk), "--record", str(evidence)]
            out, err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                self.assertEqual(checker.main(args + ["--require-all-reported-pass"]), 2)
                self.assertEqual(json.loads(out.getvalue())["case_counts"]["NOT_RUN"], 15)
                evidence.write_text('{"schema_version":1,"schema_version":2}', encoding="utf-8")
                self.assertEqual(checker.main(args), 1)
            self.assertIn("Duplicate field", err.getvalue())


    def test_pbs_is_opt_in_and_cannot_borrow_passes_from_other_tracks(self):
        base_rows = [
            upgrade_row() if case == "AND-H01" else result(track, case)
            for track, case in checker.CHECKLIST
        ]
        self.assertTrue(self.check(*base_rows)["all_handoff_cases_reported_pass"])
        pbs_row = {
            **result(case="PBS-H02"),
            "track": "pbs-4.2",
            "pbs_build": "4.2.1",
            "disposable_lab": True,
            "topology_and_acl": "PRIVATE-PBS-ACL",
        }
        with self.assertRaises(checker.RecordError):
            self.check(pbs_row)
        summary = checker.check_acceptance(
            COMMIT, TAG, [proof()], record(*base_rows, pbs_row),
            upgrade_from=(PRIOR_COMMIT, PRIOR_TAG, previous()), include_pbs=True,
        )
        self.assertEqual(summary["scope"], "physical_android_pve_and_pbs_read_only_handoff")
        self.assertEqual(summary["case_counts"]["NOT_RUN"], 4)
        self.assertEqual(summary["case_counts"]["PASS"], 16)
        self.assertFalse(summary["all_handoff_cases_reported_pass"])
        self.assertFalse(summary["release_approval"])
        self.assertNotIn("PRIVATE", json.dumps(summary))
        rows = [
            {**pbs_row, "case_id": case} for _, case in checker.PBS_READ_CHECKLIST
        ]
        full = checker.check_acceptance(
            COMMIT, TAG, [proof()], record(*base_rows, *rows),
            upgrade_from=(PRIOR_COMMIT, PRIOR_TAG, previous()), include_pbs=True,
        )
        self.assertEqual(full["case_counts"]["PASS"], 20)
        self.assertTrue(full["all_handoff_cases_reported_pass"])
        self.assertFalse(full["release_approval"])

    def test_pbs_exact_candidate_lab_acl_and_physical_device_are_required(self):
        row = {
            **result(case="PBS-H01"),
            "track": "pbs-4.2",
            "pbs_build": "4.2.1",
            "disposable_lab": True,
            "topology_and_acl": "PRIVATE-PBS-ACL",
        }
        for change in (
            {"pbs_build": "4.2"},
            {"pbs_build": "4.1.2"},
            {"pbs_build": None, "pve_build": "4.2.1"},
            {"disposable_lab": 1},
            {"topology_and_acl": "unknown"},
            {"physical_android": False},
            {"android_version": "unknown"},
            {"apk_sha256": "f" * 64},
            {"track": "pve-9.2"},
        ):
            with self.subTest(change=change), self.assertRaises(checker.RecordError):
                checker.check_acceptance(
                    COMMIT, TAG, [proof()], record({**row, **change}), include_pbs=True,
                )
        with self.assertRaises(checker.RecordError):
            checker.check_acceptance(COMMIT, TAG, [proof()], record(row, row), include_pbs=True)

    def test_cli_pbs_inclusion_accounts_for_five_missing_cases(self):
        with tempfile.TemporaryDirectory() as temp:
            apk = Path(temp) / "apk.json"
            evidence = Path(temp) / "evidence.json"
            apk.write_text(json.dumps(proof()), encoding="utf-8")
            evidence.write_text(json.dumps(record()), encoding="utf-8")
            args = ["--commit", COMMIT, "--tag", TAG, "--apk-proof", str(apk), "--record", str(evidence)]
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                code = checker.main(args + ["--include-pbs", "--require-all-reported-pass"])
            self.assertEqual(code, 2)
            self.assertEqual(json.loads(out.getvalue())["case_counts"]["NOT_RUN"], 20)
