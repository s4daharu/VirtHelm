import hashlib
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import verify_release_apk as verifier

VERSION = "0.1.181"
ABI = "arm64-v8a"
APK = f"VirtHelm-v{VERSION}-{ABI}.apk"
OTHER = f"VirtHelm-v{VERSION}-armeabi-v7a.apk"
SIGNER = "a" * 64
SDK_TOOLS = Path("/fixture/sdk/build-tools")
CODE = 2647


def sha(data):
    return hashlib.sha256(data).hexdigest()


class VerifyReleaseApkTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.apk = Path(directory.name) / APK
        self.manifest = Path(directory.name) / "SHA256SUMS.txt"
        self.make_apk()

    def make_apk(self, abi=ABI, *, include_flutter=True):
        with ZipFile(self.apk, "w") as apk:
            apk.writestr("AndroidManifest.xml", "fixture")
            apk.writestr("classes.dex", "fixture")
            apk.writestr(f"lib/{abi}/libapp.so", "fixture")
            if include_flutter:
                apk.writestr(f"lib/{abi}/libflutter.so", "fixture")
        self.apk_sha = sha(self.apk.read_bytes())
        self.manifest_text = f"{self.apk_sha}  {APK}\n{'b' * 64}  {OTHER}\n"
        self.set_manifest(self.manifest_text)

    def set_manifest(self, data):
        self.manifest.write_text(data, encoding="ascii")
        self.manifest_sha = sha(self.manifest.read_bytes())

    def verify(self, **overrides):
        parameters = dict(
            apk_sha=self.apk_sha, manifest_sha=self.manifest_sha,
            signer_sha=SIGNER, version=VERSION, code=CODE, abi=ABI,
            tools=SDK_TOOLS,
        )
        parameters.update(overrides)
        return verifier.verify(self.apk, self.manifest, **parameters)

    def test_checks_both_android_tools_and_returns_exact_evidence(self):
        reports = [
            f"Verifies\nNumber of signers: 1\nV2 Signer: certificate SHA-256 digest: {SIGNER}\n",
            f"package: name='{verifier.PACKAGE}' versionCode='{CODE}' versionName='{VERSION}'\n",
        ]
        with patch.object(verifier, "_tool", side_effect=reports) as tool:
            report = self.verify()
        self.assertEqual([call.args[1] for call in tool.call_args_list], ["apksigner", "aapt"])
        self.assertEqual(report["apk_sha256"], self.apk_sha)
        self.assertEqual(report["manifest_sha256"], self.manifest_sha)
        self.assertEqual(report["signer_sha256"], SIGNER)
        self.assertEqual(report["version_code"], CODE)

    def test_manifest_requires_two_exact_safe_unique_names(self):
        for text in (
            self.manifest_text.splitlines()[0],
            self.manifest_text + f"{self.apk_sha}  {APK}\n",
            self.manifest_text.replace(OTHER, "../other.apk"),
            self.manifest_text.replace(OTHER, "VirtHelm-v0.1.180-armeabi-v7a.apk"),
            " " * (verifier.MANIFEST_LIMIT + 1),
        ):
            with self.subTest(text=text[:32]):
                self.set_manifest(text)
                with patch.object(verifier, "_tool") as tool, self.assertRaises(ValueError):
                    self.verify()
                tool.assert_not_called()

    def test_checksums_must_match_both_trusted_inputs_and_the_bytes(self):
        with patch.object(verifier, "_tool") as tool:
            with self.assertRaisesRegex(ValueError, "Checksum file"):
                self.verify(manifest_sha="c" * 64)
            with self.assertRaisesRegex(ValueError, "entry differs"):
                self.verify(apk_sha="c" * 64)
            with self.apk.open("ab") as modified:
                modified.write(b"changed")
            with self.assertRaisesRegex(ValueError, "APK SHA-256"):
                self.verify()
        tool.assert_not_called()

    def test_native_libraries_and_split_fail_before_android_tools(self):
        with patch.object(verifier, "_tool") as tool:
            self.make_apk("armeabi-v7a")
            with self.assertRaisesRegex(ValueError, "ABI layout"):
                self.verify()
            self.make_apk(include_flutter=False)
            with self.assertRaisesRegex(ValueError, "Flutter native libraries"):
                self.verify()
        tool.assert_not_called()

    def test_only_one_expected_signer_is_accepted(self):
        one = f"Number of signers: 1\nSigner #1 certificate SHA-256 digest: {SIGNER}\n"
        verifier.check_signer(one, SIGNER)
        for report in (
            one.replace("signers: 1", "signers: 2"),
            one.replace(SIGNER, "c" * 64),
            one + f"Signer #2 certificate SHA-256 digest: {SIGNER}\n",
            f"Number of signers: 1\nV2 Signer: public key SHA-256 digest: {SIGNER}",
        ):
            with self.assertRaisesRegex(ValueError, "expected release signer"):
                verifier.check_signer(report, SIGNER)

    def test_package_version_and_code_are_all_required(self):
        correct = f"package: name='{verifier.PACKAGE}' versionCode='{CODE}' versionName='{VERSION}'"
        verifier.check_package(correct, VERSION, CODE)
        for report in (
            correct.replace(verifier.PACKAGE, "other.package"),
            correct.replace(str(CODE), "1647"),
            correct.replace(VERSION, "0.1.180"),
            correct + "\npackage: malformed",
        ):
            with self.assertRaisesRegex(ValueError, "version code"):
                verifier.check_package(report, VERSION, CODE)
