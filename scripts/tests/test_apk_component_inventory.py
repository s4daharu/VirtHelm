"""Offline exact-artifact, ABI and bounded executable component checks."""

import hashlib
import json
from pathlib import Path
import subprocess
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import apk_component_inventory as report

ABI = "arm64-v8a"
def elf_fixture(abi):
    arm64 = abi == "arm64-v8a"
    size = 64 if arm64 else 52
    header = bytearray(size)
    header[:7] = b"\x7fELF" + bytes((2 if arm64 else 1, 1, 1))
    struct.pack_into("<HHI", header, 16, 3, 183 if arm64 else 40, 1)
    struct.pack_into("<H", header, 52 if arm64 else 40, size)
    return bytes(header) + b"synthetic payload"


ROWS = [
    ("lib/arm64-v8a/libapp.so", elf_fixture(ABI)),
    ("classes2.dex", b"synthetic secondary dex"),
    ("AndroidManifest.xml", b"synthetic manifest"),
    ("assets/private-note.txt", b"excluded fixture"),
    ("classes.dex", b"synthetic dex"),
]


class ApkInventoryTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.apk = Path(tmp.name) / "local.apk"

    def fixture(self, rows=ROWS):
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with zipfile.ZipFile(self.apk, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                for name, value in rows:
                    archive.writestr(name, value)
        return hashlib.sha256(self.apk.read_bytes()).hexdigest()

    def test_exact_bytes_and_stable_output_without_assets_or_local_paths(self):
        sha = self.fixture()
        output = report.inventory(self.apk, sha, ABI)
        self.assertEqual(output["apk"], dict(sha256=sha, size_bytes=self.apk.stat().st_size, abi=ABI))
        order = [4, 1, 0]
        self.assertEqual(
            output["components"],
            [dict(path=ROWS[i][0], size_bytes=len(ROWS[i][1]),
                  sha256=hashlib.sha256(ROWS[i][1]).hexdigest(), kind=kind)
             for i, kind in zip(order, ("dex", "dex", "native"))],
        )
        self.assertNotIn(str(self.apk), json.dumps(output))
        self.assertNotIn("excluded fixture", json.dumps(output))
        self.assertEqual(output, report.inventory(self.apk, sha, ABI))
        reversed_sha = self.fixture(list(reversed(ROWS)))
        self.assertEqual(
            output["components"], report.inventory(self.apk, reversed_sha, ABI)["components"]
        )

    def test_fails_on_wrong_digest_or_expected_abi(self):
        sha = self.fixture()
        with self.assertRaisesRegex(ValueError, "does not match"):
            report.inventory(self.apk, "0" * 64, ABI)
        with self.assertRaisesRegex(ValueError, "ABI layout"):
            report.inventory(self.apk, sha, "armeabi-v7a")
        with self.assertRaisesRegex(ValueError, "lowercase"):
            report.inventory(self.apk, "wrong", ABI)

    def test_rejects_ambiguous_or_incomplete_layout(self):
        for rows, message in [
            (ROWS + [ROWS[0]], "duplicate"),
            (ROWS + [("lib/armeabi-v7a/libunexpected.so", b"mixed")], "ABI layout"),
            (ROWS + [("lib/arm64-v8a/nested/libunexpected.so", b"nested")], "ABI layout"),
            (ROWS[:-1], "missing"),
            (ROWS[1:], "missing"),
            (ROWS[:-1] + [("classes.dex", b"")], "empty"),
        ]:
            with self.subTest(message=message):
                with self.assertRaisesRegex(ValueError, message):
                    report.inventory(self.apk, self.fixture(rows), ABI)

    def test_rejects_mislabeled_or_invalid_native_bytes_for_each_split(self):
        for abi, other in [(ABI, "armeabi-v7a"), ("armeabi-v7a", ABI)]:
            name = f"lib/{abi}/libapp.so"
            good = elf_fixture(abi)
            sha = self.fixture([(name, good), *ROWS[1:]])
            self.assertEqual(report.inventory(self.apk, sha, abi)["apk"]["abi"], abi)
            for bad in (
                b"not ELF", good[:20], elf_fixture(other),
                good[:5] + b"\x02" + good[6:],  # Big-endian EI_DATA.
                good[:16] + b"\x02" + good[17:],  # ET_EXEC rather than ET_DYN.
                good[:18] + b"\x3e\x00" + good[20:],  # EM_X86_64.
            ):
                with self.subTest(abi=abi, header=bad[:20]):
                    sha = self.fixture([(name, bad), *ROWS[1:]])
                    with self.assertRaisesRegex(ValueError, "ELF header"):
                        report.inventory(self.apk, sha, abi)

    def test_enforces_archive_entry_and_executable_byte_limits(self):
        sha = self.fixture()
        for name, limit, message in [
            ("APK_LIMIT", self.apk.stat().st_size - 1, "archive size"),
            ("ENTRY_LIMIT", len(ROWS) - 1, "entry limit"),
            ("COMPONENT_LIMIT", 5, "component size"),
        ]:
            with self.subTest(limit=name), patch.object(report, name, limit):
                with self.assertRaisesRegex(ValueError, message):
                    report.inventory(self.apk, sha, ABI)

    def test_component_crc_failure_prevents_an_inventory(self):
        with zipfile.ZipFile(self.apk, "w") as archive:
            for name, data in ROWS:
                archive.writestr(name, data)
        original = self.apk.read_bytes()
        self.assertEqual(original.count(ROWS[0][1]), 1)
        changed = original.replace(ROWS[0][1], b"x" * len(ROWS[0][1]), 1)
        self.apk.write_bytes(changed)
        with self.assertRaisesRegex(zipfile.BadZipFile, "Bad CRC"):
            report.inventory(self.apk, hashlib.sha256(changed).hexdigest(), ABI)

    def test_cli_is_atomic_on_invalid_zip_and_success_uses_json_stdout(self):
        def invoke(sha):
            return subprocess.run(
                [sys.executable, str(SCRIPTS / "apk_component_inventory.py"), str(self.apk),
                 "--sha256", sha, "--abi", ABI],
                capture_output=True, text=True, check=False,
            )

        valid = invoke(self.fixture())
        self.assertEqual(valid.returncode, 0)
        self.assertEqual(valid.stderr, "")
        self.assertEqual(len(json.loads(valid.stdout)["components"]), 3)
        self.apk.write_bytes(b"not an archive")
        invalid = invoke(hashlib.sha256(self.apk.read_bytes()).hexdigest())
        self.assertEqual(invalid.returncode, 1)
        self.assertEqual(invalid.stdout, "")
        self.assertIn("inventory failed", invalid.stderr)
