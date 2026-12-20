"""Offline release component evidence. Synthetic inputs, never signed or installed."""
import copy
import hashlib
import json
import os
import stat
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from test_apk_component_inventory import elf_fixture
from test_flutter_dependency_inventory import fixture
import flutter_dependency_inventory as deps

SCRIPTS = Path(__file__).resolve().parents[1]
ABI = "arm64-v8a"
VERSION = "0.1.164"
CODE = 2634
MARK = "META-INF/androidx.core_core.version"
UNKNOWN = "META-INF/kotlinx_coroutines_android.version"


def sha(data):
    return hashlib.sha256(data).hexdigest()


class ReleaseComponentEvidenceTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.apk = self.root / "review.apk"
        self.lock = self.root / "pubspec.lock"
        self.lock.write_bytes(b"offline source lock")
        self.ident = self.root / "identity.json"
        self.source = self.root / "resolved.json"
        with zipfile.ZipFile(self.apk, "w", compression=zipfile.ZIP_DEFLATED) as z:
            for name in ["libapp.so", "libflutter.so"]:
                z.writestr(f"lib/{ABI}/{name}", elf_fixture(ABI))
            z.writestr("classes.dex", b"fixture bytecode")
            z.writestr("AndroidManifest.xml", b"fixture; identity inputs are synthetic")
            z.writestr(MARK, b"1.13.1\n")
            z.writestr(UNKNOWN, b"PRIVATE_FIXTURE_MARKER")
            z.writestr("assets/private.txt", b"PRIVATE_FIXTURE_CONTENT")
        self.digest = sha(self.apk.read_bytes())
        self.id_report = dict(schema_version=2, package="com.s4daharu.virthelm",
                              version_name=VERSION, version_code=CODE, abi=ABI,
                              file=f"VirtHelm-v{VERSION}-{ABI}.apk", apk_sha256=self.digest,
                              manifest_sha256="b"*64, signer_sha256="c"*64,
                              application_policy={field: False for field in (
                                  "allow_backup", "uses_cleartext_traffic", "debuggable",
                                  "test_only", "network_security_config_declared")})
        self.src_report = deps.project(fixture(), self.lock.read_bytes(), "3.44.4")
        self.ident.write_text(json.dumps(self.id_report))
        self.source.write_text(json.dumps(self.src_report))
        self.args = [sys.executable, str(SCRIPTS / "release_component_evidence.py"),
                     str(self.apk), str(self.ident), str(self.source), str(self.lock),
                     "--apk-sha256", self.digest, "--abi", ABI, "--version", VERSION,
                     "--version-code", str(CODE), "--identity-sha256",
                     sha(self.ident.read_bytes()), "--source-sha256", sha(self.source.read_bytes())]

    def run_cli(self, *more, ok=False):
        result = subprocess.run(self.args + list(more), capture_output=True, timeout=8)
        if ok:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stdout, b"")
            self.assertNotIn(str(self.root).encode(), result.stderr)
            self.assertNotIn(b"PRIVATE_FIXTURE", result.stderr)
        return result.stdout

    def set_report(self, path, report):
        path.write_text(json.dumps(report))
        arg = "--identity-sha256" if path == self.ident else "--source-sha256"
        return [arg, sha(path.read_bytes())]

    def test_exact_observations_separate_from_source_only_and_unknown(self):
        first = self.run_cli(ok=True)
        self.assertEqual(first, self.run_cli(ok=True))
        result = json.loads(first)
        self.assertEqual(result["format"], "virthelm.partial-component-evidence.v1")
        self.assertEqual(result["release"]["apk_sha256"], self.digest)
        self.assertEqual(result["release"]["version_code"], CODE)
        observed = result["observed_in_apk"]
        self.assertEqual(len(observed["executables"]), 3)
        self.assertEqual(observed["executables"][0],
                         dict(kind="dex", path="classes.dex", size_bytes=16,
                              sha256=sha(b"fixture bytecode")))
        self.assertEqual(observed["android_version_markers"], [
            {"path": MARK, "declared_version": "1.13.1"},
            {"path": UNKNOWN, "declared_version": None}])
        src = result["resolved_in_source"]
        self.assertEqual(src["packages"], self.src_report["packages"])
        self.assertEqual(src["pubspec_lock_sha256"], sha(self.lock.read_bytes()))
        self.assertNotIn("client", json.dumps(observed))
        self.assertNotIn("libflutter.so", json.dumps(src))
        self.assertNotIn(b"PRIVATE_FIXTURE", first)
        self.assertNotIn(str(self.root).encode(), first)
        self.assertIn("source_to_apk_provenance", result["not_established"])
        self.assertIn("licenses", result["not_established"])
        self.assertNotIn("bomFormat", result)

    def test_rejects_other_release_and_digests(self):
        for option, value in [("--apk-sha256","0"*64), ("--identity-sha256","0"*64),
                              ("--source-sha256","0"*64), ("--abi","armeabi-v7a"),
                              ("--version","0.1.165"), ("--version-code","1634")]:
            with self.subTest(option=option):
                self.run_cli(option, value)
        self.lock.write_bytes(b"different checkout lock")
        self.run_cli()

    def test_rejects_unsupported_schema_mixed_identity_and_policy(self):
        for key, value in [("schema_version", 1), ("schema_version", 2.0),
                           ("apk_sha256", "f"*64), ("version_name", "0.1.165"),
                           ("version_code", float(CODE)), ("abi", "armeabi-v7a"),
                           ("file","PRIVATE_FIXTURE"), ("package","unrelated.app"),
                           ("signer_sha256", "invalid"), ("manifest_sha256", ""),
                           ("application_policy", {**self.id_report["application_policy"],
                                                   "debuggable": 0})]:
            with self.subTest(key=key, value=value):
                self.run_cli(*self.set_report(self.ident, {**self.id_report, key: value}))

    def test_rejects_invalid_or_inconsistent_source_graph_even_if_input_pinned(self):
        for mutate in [
            lambda r: r.update(schema=True), lambda r: r["app"].update(version="0.1.16+1"),
            lambda r: r["packages"][0].update(scope="development"),
            lambda r: r["packages"][0].update(source="path"),
            lambda r: r["packages"][0].update(dependencies=["absent"]),
            lambda r: r["packages"].append(copy.deepcopy(r["packages"][0])),
            lambda r: r["packages"][0].update(name="x"*300),
            lambda r: r["packages"][0].update(dependencies=["shared"]*2000),
            lambda r: r["packages"][0].update(private_path="/PRIVATE_FIXTURE"),
            lambda r: r["sdk_versions"].update(Flutter="LOCAL_PRIVATE_FIXTURE")]:
            with self.subTest(mutation=mutate):
                report = copy.deepcopy(self.src_report)
                mutate(report)
                self.run_cli(*self.set_report(self.source, report))

    def test_rejects_duplicate_json_fields_unbounded_and_non_regular_inputs(self):
        for data in [b'{"schema":1,"schema":2}', b'['*1200 + b']'*1200,
                     b' '*(5*1024*1024)]:
            self.source.write_bytes(data)
            self.run_cli("--source-sha256", sha(data))
        if hasattr(os, "mkfifo"):
            self.source.unlink()
            os.mkfifo(self.source)
            self.run_cli()
            self.source.unlink()
            self.source.write_text(json.dumps(self.src_report))
            self.apk.unlink()
            os.mkfifo(self.apk)
            self.run_cli()

    def repin_apk(self, **updates):
        digest = sha(self.apk.read_bytes())
        return ["--apk-sha256", digest, *self.set_report(
            self.ident, {**self.id_report, "apk_sha256": digest, **updates})]

    def test_real_split_layout_required_even_with_matching_review_digests(self):
        peer = "armeabi-v7a"
        code = CODE - 1000
        with zipfile.ZipFile(self.apk, "w") as arc:
            arc.writestr("AndroidManifest.xml", b"reviewed fixture")
            arc.writestr("classes.dex", b"fixture bytecode")
            for name in ("libflutter.so", "libapp.so"):
                arc.writestr(f"lib/{peer}/{name}", elf_fixture(peer))
        # APK and identity digests match, but ABI really differs.
        self.run_cli(*self.repin_apk())
        cli = self.repin_apk(abi=peer, file=f"VirtHelm-v{VERSION}-{peer}.apk", version_code=code)
        result = json.loads(self.run_cli(*cli, "--abi", peer, "--version-code", str(code), ok=True))
        self.assertEqual(result["release"]["abi"], peer)
        self.assertEqual(result["observed_in_apk"]["android_version_markers"], [])
        self.assertEqual(result["resolved_in_source"]["app"]["version"], VERSION + "+1")

    def test_bounded_release_directory_disallows_hidden_extra_directory_records(self):
        import release_component_evidence as module
        from io import BytesIO
        # ZIP parsers may treat the 20 bytes before EOCD as an optional ZIP64
        # locator even when they occur inside a valid final entry comment.
        for comment in [b"PK\x06\x07" + bytes(16), b"x"]:
            tmp = BytesIO()
            with zipfile.ZipFile(tmp, "w") as archive:
                entry = zipfile.ZipInfo("file.txt")
                entry.comment = comment
                archive.writestr(entry, b"1")
            if comment.startswith(b"PK"):
                with self.assertRaises(ValueError):
                    module.bounded_directory(tmp)
            else:
                module.bounded_directory(tmp)
                for bad in (0, 2, 65535):
                    data = bytearray(tmp.getvalue())
                    struct.pack_into("<HH", data, len(data)-22+8, bad, bad)
                    with self.assertRaises(ValueError):
                        module.bounded_directory(BytesIO(data))

    def test_malformed_command_line_does_not_echo_private_arguments(self):
        self.run_cli("--version-code", "PRIVATE_FIXTURE")

    def assemble_direct(self):
        import release_component_evidence as module
        return module.assemble(SimpleNamespace(
            apk=self.apk, identity=self.ident, source=self.source, lock=self.lock,
            apk_sha256=self.digest, identity_sha256=sha(self.ident.read_bytes()),
            source_sha256=sha(self.source.read_bytes()), version=VERSION,
            version_code=CODE, abi=ABI))

    def test_preflight_and_inventory_under_same_inode_edit_use_verified_copy(self):
        import release_component_evidence as module
        inode = self.apk.stat().st_ino
        original_preflight = module.bounded_directory
        snapshot_hashes = []

        def edit_during_preflight(stream):
            details = os.fstat(stream.fileno())
            self.assertNotEqual(details.st_ino, inode)
            if os.name == "posix":
                self.assertEqual(stat.S_IMODE(details.st_mode) & 0o077, 0)
            with self.apk.open("r+b") as current:
                current.write(b"changed in place, not a ZIP")
            self.assertEqual(self.apk.stat().st_ino, inode)
            snapshot_hashes.append(sha(stream.read()))
            return original_preflight(stream)

        with patch.object(module, "bounded_directory", edit_during_preflight):
            with self.assertRaises(ValueError):
                self.assemble_direct()
        # Parser was given the pinned bytes even though the source changed.
        self.assertEqual(snapshot_hashes, [self.digest])

    def test_path_replacement_after_snapshot_is_rejected(self):
        import release_component_evidence as module
        original_preflight = module.bounded_directory
        replacing = self.root / "replacement.apk"
        replacing.write_bytes(b"replacement")

        def replace_during_preflight(stream):
            # Keep the original inode and bytes unchanged and replace the path.
            self.apk.rename(self.root / "moved.apk")
            replacing.replace(self.apk)
            return original_preflight(stream)

        with patch.object(module, "bounded_directory", replace_during_preflight):
            with self.assertRaises(ValueError):
                self.assemble_direct()

    def test_rejects_wrong_apk_digest_before_any_zip_parsing(self):
        import release_component_evidence as module
        self.apk.write_bytes(b"malformed, not the right APK")
        with patch.object(module, "bounded_directory") as parse:
            with self.assertRaises(ValueError):
                self.assemble_direct()
        parse.assert_not_called()

    def test_private_copy_stops_at_cap_even_if_input_grows(self):
        import release_component_evidence as module
        from io import BytesIO
        payload = b"x" * 256
        output = BytesIO()
        with self.assertRaises(ValueError):
            module.copy_apk(BytesIO(payload), output, sha(payload), limit=32)
        self.assertLessEqual(len(output.getvalue()), 32)

    def test_directory_rejects_per_entry_split_disk_and_zip64_metadata(self):
        import release_component_evidence as module
        from io import BytesIO
        original = self.apk.read_bytes()
        offset = struct.unpack_from("<I", original, len(original) - 6)[0]
        for delta, fmt, value in [(34, "<H", 1), (20, "<I", 0xFFFFFFFF),
                                  (24, "<I", 0xFFFFFFFF), (42, "<I", 0xFFFFFFFF)]:
            with self.subTest(directory_offset=delta):
                data = bytearray(original)
                struct.pack_into(fmt, data, offset + delta, value)
                with self.assertRaises(ValueError):
                    module.bounded_directory(BytesIO(data))
        for tag in (0xCAFE, 0x0001):
            with self.subTest(extra_tag=tag):
                tmp = BytesIO()
                with zipfile.ZipFile(tmp, "w") as archive:
                    entry = zipfile.ZipInfo("file.txt")
                    entry.extra = struct.pack("<HH", tag, 0)
                    archive.writestr(entry, b"1")
                if tag == 0x0001:
                    with self.assertRaises(ValueError):
                        module.bounded_directory(tmp)
                else:
                    module.bounded_directory(tmp)

    def test_wrong_marker_contents_and_zip_directory_are_rejected_or_redacted(self):
        # A ZIP format outside the documented release profile is not an empty BOM.
        with zipfile.ZipFile(self.apk, "a") as arc:
            arc.comment = b"non-release archive comment"
        self.run_cli(*self.repin_apk())

    def test_rejects_apk_changed_while_preserving_expected_identity(self):
        with zipfile.ZipFile(self.apk, "a") as apk:
            apk.writestr("assets/new", b"more bytes")
        self.run_cli()


if __name__ == "__main__":
    unittest.main()
