import contextlib
import copy
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_restore_lab_record as checker


TAG = "v0.1.310-build-724"
CASE_IDS = (
    "source_unchanged",
    "durable_reserve",
    "one_submission",
    "worker_result",
    "stopped_isolated_target",
    "durable_reopen",
    "android_runtime",
)


class RestoreLabRecordTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.repo = self.root / "fixture-repo"
        self.repo.mkdir()
        self.git("init", "-q")
        (self.repo / "app").mkdir()
        (self.repo / "app" / "pubspec.yaml").write_text(
            "version: 0.1.310+1\n", encoding="utf-8"
        )
        self.git("add", "app/pubspec.yaml")
        self.git("-c", "user.email=fixture@example.invalid", "-c", "user.name=Fixture",
                 "commit", "-qm", "synthetic")
        self.commit = self.git("rev-parse", "HEAD").strip()
        self.git("tag", TAG)
        self.proof = {
            "schema_version": 2, "package": "com.s4daharu.virthelm",
            "version_name": "0.1.310", "version_code": 2725, "abi": "arm64-v8a",
            "file": "VirtHelm-v0.1.310-arm64-v8a.apk",
            "apk_sha256": "b" * 64, "signer_sha256": "c" * 64,
            "manifest_sha256": "d" * 64,
            "application_policy": {
                "allow_backup": False, "debuggable": False,
                "network_security_config_declared": False, "test_only": False,
                "uses_cleartext_traffic": False,
            },
        }
        self.approval = {
            "scope": "isolated_qemu_9_2_alternate_vmid_v1",
            "approval_ref": "ref-" + "a" * 32,
            "lab_run_ref": "ref-" + "b" * 32,
            "source_sha256": "e" * 64,
            "candidate": {
                "app_commit": self.commit, "release_tag": TAG,
                **{k: self.proof[k] for k in (
                    "abi", "version_code", "apk_sha256", "signer_sha256", "manifest_sha256",
                )},
            },
            "packages": {
                "pve-manager": "9.2.0", "qemu-server": "9.1.15",
                "libpve-storage-perl": "9.1.5", "libpve-common-perl": "9.1.12",
                "libpve-guest-common-perl": "6.0.3",
            },
        }

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-C", str(self.repo), *args], text=True,
        )

    def record(self, statuses=None):
        statuses = statuses or {}
        return {
            "schema_version": 1,
            "approved_scope": copy.deepcopy(self.approval),
            "results": [
                {"case": case, "status": statuses.get(case, "NOT_RUN")}
                for case in CASE_IDS
            ],
        }

    def report(self, record=None, proof=None, approval=None):
        return checker.check_restore_lab_record(
            self.commit, TAG, self.proof if proof is None else proof,
            self.approval if approval is None else approval,
            self.record() if record is None else record, git_repo=self.repo,
        )

    @staticmethod
    def row(record, case):
        return next(row for row in record["results"] if row["case"] == case)

    def all_pass(self):
        # Pure illustrative claims; never a real record or approval.
        facts = {
            "source_unchanged": {
                "before_sha256": "e" * 64, "after_sha256": "e" * 64,
                "read_only_source": True,
            },
            "durable_reserve": {"committed_before_dispatch": True},
            "one_submission": {
                "attempts": 1, "no_retry": True, "no_cleanup_or_release": True,
            },
            "worker_result": {
                "exact_receipt": True, "process_and_principal_matched": True,
                "result": "STOPPED_OK",
            },
            "stopped_isolated_target": {
                "read_began_after_worker": True, "independent_complete_inventory": True,
                "exact_unique_stopped_non_template": True, "isolated_scratch": True,
                "no_network_or_autostart": True,
            },
            "durable_reopen": {"same_hold_after_interruption": True, "no_new_permit": True},
            "android_runtime": {
                "physical_device": True, "api_level": 36,
                "apk_sha256": self.proof["apk_sha256"],
            },
        }
        rec = self.record({case: "PASS" for case in CASE_IDS})
        for index, row in enumerate(rec["results"], start=1):
            row.update(evidence_ref=f"ref-{index:032x}", facts=facts[row["case"]])
        return rec

    def test_explicit_blocked_inconclusive_and_fail_remain_distinct(self):
        record = self.record({
            "source_unchanged": "FAIL", "durable_reserve": "BLOCKED",
            "android_runtime": "INCONCLUSIVE",
        })
        self.row(record, "source_unchanged").update(
            reason="OBSERVATION_CONTRADICTED", evidence_ref="ref-" + "1" * 32,
        )
        self.row(record, "durable_reserve")["reason"] = "AUTHORITY_NOT_REVIEWED"
        self.row(record, "android_runtime")["reason"] = "DEVICE_MISSING"
        report = self.report(record)
        self.assertEqual([r["status"] for r in report["cases"]],
                         ["FAIL", "BLOCKED", "NOT_RUN", "NOT_RUN",
                          "NOT_RUN", "NOT_RUN", "INCONCLUSIVE"])
        self.assertIs(report["release_approval"], False)
        self.assertNotIn("all_pass", report)

    def test_all_reported_pass_never_certifies_or_echoes_facts(self):
        report = self.report(self.all_pass())
        self.assertEqual(sum(row["status"] == "PASS" for row in report["cases"]), 7)
        self.assertIs(report["release_approval"], False)
        self.assertIs(report["observation_verified"], False)
        out = json.dumps(report)
        for key in ("before_sha256", "approval_ref", "evidence_ref", "packages", "app_commit"):
            self.assertNotIn(key, out)

    def test_missing_duplicate_unknown_and_implicit_status_are_rejected(self):
        for edit in [
            lambda rows: rows.pop(),
            lambda rows: rows.__setitem__(1, copy.deepcopy(rows[0])),
            lambda rows: rows[0].update(case="unreviewed"),
            lambda rows: rows[0].pop("status"),
        ]:
            rec = self.record()
            edit(rec["results"])
            with self.assertRaises(checker.RecordError):
                self.report(rec)

    def test_rejects_scope_artifact_signer_tuple_or_source_substitution(self):
        for edit in [
            lambda scope: scope.update(approval_ref="ref-" + "9" * 32),
            lambda scope: scope.update(source_sha256="f" * 64),
            lambda scope: scope["packages"].update({"qemu-server": "9.1.16"}),
            lambda scope: scope["packages"].update({"pve-manager": "9.3.0"}),
            lambda scope: scope["candidate"].update(signer_sha256="f" * 64),
            lambda scope: scope["candidate"].update(version_code=2725.0),
        ]:
            rec = self.record()
            edit(rec["approved_scope"])
            with self.assertRaises(checker.RecordError):
                self.report(rec)
        with self.assertRaises(checker.RecordError):
            self.report(proof={**self.proof, "apk_sha256": "f" * 64})
        # Real local Git relation, not a mocked status.
        self.git("tag", "-d", TAG)
        with self.assertRaises(checker.RecordError):
            self.report()

    def test_source_target_worker_and_runtime_are_not_interchangeable(self):
        for case, field, bad in [
            ("source_unchanged", "after_sha256", "f" * 64),
            ("source_unchanged", "read_only_source", False),
            ("one_submission", "attempts", True),
            ("one_submission", "no_cleanup_or_release", False),
            ("worker_result", "result", "WARNINGS"),
            ("stopped_isolated_target", "read_began_after_worker", False),
            ("stopped_isolated_target", "no_network_or_autostart", False),
            ("android_runtime", "physical_device", False),
            ("android_runtime", "api_level", 27),
            ("android_runtime", "apk_sha256", "f" * 64),
        ]:
            rec = self.all_pass()
            self.row(rec, case)["facts"][field] = bad
            with self.subTest(case=case, field=field), self.assertRaises(checker.RecordError):
                self.report(rec)
        for case in ("worker_result", "android_runtime", "durable_reserve"):
            rec = self.all_pass()
            row = self.row(rec, case)
            row.clear()
            row.update(case=case, status="NOT_RUN")
            with self.subTest(case=case), self.assertRaises(checker.RecordError):
                self.report(rec)

    def test_schema_disallows_sensitive_freeform_or_reused_evidence(self):
        markers = ("https://example.invalid", "UPID:private", "test-token-secret")
        for marker in markers:
            for edit in [
                lambda rec: self.row(rec, "android_runtime").update(note=marker),
                lambda rec: self.row(rec, "worker_result")["facts"].update(upid=marker),
                lambda rec: self.row(rec, "source_unchanged").update(evidence_ref=marker),
                lambda rec: rec["approved_scope"].update(endpoint=marker),
            ]:
                rec = self.all_pass()
                edit(rec)
                with self.assertRaises(checker.RecordError) as ex:
                    self.report(rec)
                self.assertNotIn(marker, str(ex.exception))
        rec = self.all_pass()
        self.row(rec, "android_runtime")["evidence_ref"] = self.row(rec, "worker_result")["evidence_ref"]
        with self.assertRaises(checker.RecordError):
            self.report(rec)

    def test_proof_must_be_exact_verifier_shape_with_canonical_filename(self):
        for delta in [
            {"schema_version": 2.0},
            {"file": "https://private.invalid/SECRET-MARKER.apk"},
            {"file": "VirtHelm-v0.1.310-armeabi-v7a.apk"},
            {"file": "../VirtHelm-v0.1.310-arm64-v8a.apk"},
            {"endpoint": "https://private.invalid/SECRET-MARKER"},
            {"upid": "UPID:SECRET-MARKER"},
        ]:
            with self.subTest(delta=delta), self.assertRaises(checker.RecordError) as error:
                self.report(proof={**self.proof, **delta})
            self.assertNotIn("SECRET-MARKER", str(error.exception))
        proof_without_name = dict(self.proof)
        proof_without_name.pop("file")
        with self.assertRaises(checker.RecordError):
            self.report(proof=proof_without_name)

    def test_cli_rejects_duplicate_json_without_echoing_raw_material(self):
        paths = {key: self.root / f"{key}.json" for key in ("proof", "approval", "record")}
        for key, value in [("proof", self.proof), ("approval", self.approval),
                           ("record", self.record())]:
            paths[key].write_text(json.dumps(value), encoding="utf-8")
        argv = [
            "--commit", self.commit, "--tag", TAG, "--git-repo", str(self.repo),
            "--apk-proof", str(paths["proof"]), "--approved-scope", str(paths["approval"]),
            "--record", str(paths["record"]),
        ]
        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(checker.main(argv), 0)
        self.assertIs(json.loads(out.getvalue())["release_approval"], False)
        paths["record"].write_text(
            '{"schema_version":1,"schema_version":"SECRET-PRIVATE-MARKER"}', encoding="utf-8",
        )
        with contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertEqual(checker.main(argv), 1)
        self.assertNotIn("SECRET-PRIVATE-MARKER", err.getvalue())

        good = {"proof": self.proof, "approval": self.approval, "record": self.record()}
        paths["record"].write_text(json.dumps(good["record"]), encoding="utf-8")
        for key, path in paths.items():
            for literal in ("7" * 4400, "NaN", "-Infinity", "1e9999"):
                with self.subTest(input=key, literal_kind=literal[:10]):
                    path.write_text('{"schema_version":' + literal + '}', encoding="utf-8")
                    with contextlib.redirect_stderr(io.StringIO()) as err:
                        self.assertEqual(checker.main(argv), 1)
                    self.assertIn("numeric value", err.getvalue())
                    self.assertNotIn(literal, err.getvalue())
            path.write_text(json.dumps(good[key]), encoding="utf-8")

    def test_exact_candidate_git_calls_disallow_lazy_fetch_and_transports(self):
        with mock.patch("check_acceptance_record.subprocess.run", wraps=subprocess.run) as git:
            self.report()
        self.assertEqual(git.call_count, 2)
        for call in git.call_args_list:
            self.assertEqual(call.kwargs["env"]["GIT_ALLOW_PROTOCOL"], "")
            self.assertEqual(call.kwargs["env"]["GIT_NO_LAZY_FETCH"], "1")
