"""Offline split comparison against bounded synthetic APKs."""

import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile

from test_apk_component_inventory import elf_fixture

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import apk_android_version_markers as markers
import apk_component_inventory as inventory

CORE = "META-INF/androidx.core_core.version"
WORK = "META-INF/androidx.work_work-runtime.version"
COROUTINES = "META-INF/kotlinx_coroutines_android.version"


class ApkVersionMarkerTests(unittest.TestCase):
    def setUp(self):
        sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(sandbox.cleanup)
        self.root = Path(sandbox.name)

    def make_apk(self, abi, rows):
        path = self.root / (abi + ".apk")
        with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as apk:
            apk.writestr("AndroidManifest.xml", b"manifest")
            apk.writestr("classes.dex", b"synthetic")
            apk.writestr("lib/" + abi + "/libapp.so", elf_fixture(abi))
            for name, value in rows:
                apk.writestr(name, value)
        return path, hashlib.sha256(path.read_bytes()).hexdigest()

    def compare(self, left, right):
        return markers.compare(
            *self.make_apk("arm64-v8a", left),
            *self.make_apk("armeabi-v7a", right),
        )

    def test_matches_strict_versions_and_ignores_unrelated_metadata(self):
        rows = [
            (CORE, b"1.13.1\n"),
            (COROUTINES, b"1.9.0"),
            (WORK, b"2.12.0-rc01\r\n"),
            ("META-INF/other.version", b"8.9.1"),
            ("assets/androidx.core_core.version", b"0.0.1"),
        ]
        result = self.compare(rows, list(reversed(rows)))
        self.assertEqual(result["comparison"], {
            "status": "matching", "matching_versions": 3,
            "arm64_only": [], "armv7_only": [], "differences": [],
        })
        arm64 = result["splits"]["arm64-v8a"]
        self.assertEqual(arm64["apk"]["abi"], "arm64-v8a")
        self.assertEqual(arm64["versions"], {
            CORE: "1.13.1", COROUTINES: "1.9.0", WORK: "2.12.0-rc01",
        })
        self.assertEqual(arm64["unrecognized_values"], [])

    def test_invalid_or_oversized_marker_is_unknown_not_matching_or_raw(self):
        sensitive_fixture = "not a version OFFLINE_FIXTURE"
        rows = [(CORE, b"1.0"), (WORK, sensitive_fixture.encode()),
                (COROUTINES, b"1.2.3" + b"0" * 512)]
        result = self.compare(rows, rows)
        self.assertEqual(result["comparison"]["status"], "partial")
        self.assertEqual(result["comparison"]["matching_versions"], 1)
        self.assertEqual(result["splits"]["arm64-v8a"]["unrecognized_values"],
                         [WORK, COROUTINES])
        self.assertNotIn(sensitive_fixture, json.dumps(result))

    def test_missing_different_and_invalid_other_split_are_distinguished(self):
        extra = "META-INF/kotlinx_coroutines_core.version"
        result = self.compare(
            [(CORE, b"1.2.0"), (WORK, b"2.4.0"), (COROUTINES, b"1.9.0")],
            [(CORE, b"1.3.0"), (WORK, b"invalid\x00"), (extra, b"1.9.0")],
        )
        self.assertEqual(result["comparison"], {
            "status": "differs", "matching_versions": 0,
            "arm64_only": [COROUTINES], "armv7_only": [extra],
            "differences": [
                {"entry": CORE, "arm64-v8a": "1.2.0", "armeabi-v7a": "1.3.0"},
                {"entry": WORK, "arm64-v8a": "2.4.0", "armeabi-v7a": None},
            ],
        })

    def test_no_valid_markers_is_not_a_match(self):
        for rows in ([], [(CORE, b"\n")]):
            with self.subTest(rows=rows):
                result = self.compare(rows, rows)
                self.assertEqual(result["comparison"]["status"], "unavailable")
                self.assertEqual(result["comparison"]["matching_versions"], 0)

    def test_wrong_artifact_and_swapped_splits_are_rejected(self):
        arm64, sum64 = self.make_apk("arm64-v8a", [])
        armv7, sumv7 = self.make_apk("armeabi-v7a", [])
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            markers.compare(arm64, sumv7, armv7, sumv7)
        with self.assertRaisesRegex(ValueError, "ABI layout"):
            markers.compare(armv7, sumv7, arm64, sum64)

    def test_duplicate_and_marker_count_limit_are_rejected(self):
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with self.assertRaisesRegex(ValueError, "duplicate"):
                self.compare([(CORE, b"1.2.0"), (CORE, b"1.2.1")], [])
        with patch.object(inventory, "VERSION_MARKER_LIMIT", 1):
            with self.assertRaisesRegex(ValueError, "marker count"):
                self.compare([(CORE, b"1.2.0"), (WORK, b"1.2.1")], [])

    def test_cli_stable_stdout_and_fail_closed(self):
        arm64, sum64 = self.make_apk("arm64-v8a", [(CORE, b"1.2.0")])
        armv7, sumv7 = self.make_apk("armeabi-v7a", [(CORE, b"1.2.0")])
        command = [sys.executable, str(SCRIPTS / "apk_android_version_markers.py"),
                   str(arm64), str(armv7), "--arm64-sha256", sum64,
                   "--armv7-sha256", sumv7]
        first = subprocess.check_output(command)
        self.assertEqual(first, subprocess.check_output(command))
        self.assertEqual(json.loads(first)["comparison"]["status"], "matching")
        not_verified = subprocess.run([*command[:-1], "0" * 64], capture_output=True)
        self.assertNotEqual(not_verified.returncode, 0)
        self.assertEqual(not_verified.stdout, b"")


if __name__ == "__main__":
    unittest.main()
