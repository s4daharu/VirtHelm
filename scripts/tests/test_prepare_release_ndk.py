"""Offline tests for exact-revision release NDK setup."""

import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location(
    "prepare_release_ndk", ROOT / "scripts/prepare_release_ndk.py"
)
ndk = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(ndk)


class ReleaseNdkTests(unittest.TestCase):
    version = "28.2.13676358"

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.sdk = self.root / "sdk"
        self.manager = self.sdk / "cmdline-tools/latest/bin/sdkmanager"
        self.manager.parent.mkdir(parents=True)
        self.manager.touch(mode=0o755)
        self.package = self.sdk / "ndk" / self.version

    def add_package(self, version=None, compiler=True):
        self.package.mkdir(parents=True, exist_ok=True)
        (self.package / "source.properties").write_text(
            f"Pkg.Revision = {version or self.version}\n", encoding="utf-8"
        )
        if compiler:
            path = self.package / "toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch(mode=0o755)

    def test_revision_comes_from_flutter_and_matches_generated_wiring(self):
        flutter = self.root / "flutter/bin/flutter"
        flutter.parent.mkdir(parents=True)
        flutter.touch()
        extension = self.root / "flutter" / ndk.FLUTTER_EXTENSION
        extension.parent.mkdir(parents=True)
        extension.write_text(f'val ndkVersion: String = "{self.version}"\n')
        gradle = self.root / "build.gradle.kts"
        gradle.write_text("android {\n    ndkVersion = flutter.ndkVersion\n}\n")
        self.assertEqual(ndk.required_revision(flutter, gradle), self.version)
        gradle.write_text('ndkVersion = "26.0.0"')
        with self.assertRaisesRegex(ValueError, "no longer uses"):
            ndk.required_revision(flutter, gradle)

    def test_preinstalled_matching_package_avoids_download(self):
        self.add_package()
        with patch.object(ndk.subprocess, "run") as run:
            ndk.prepare(self.sdk, self.version)
            run.assert_not_called()

    def test_failed_download_retries_same_package_then_verifies(self):
        def install(*args, **kwargs):
            if run.call_count == 1:
                return subprocess.CompletedProcess(args[0], 1)
            self.add_package()
            return subprocess.CompletedProcess(args[0], 0)

        with patch.object(ndk.subprocess, "run", side_effect=install) as run, patch.object(
            ndk.time, "sleep"
        ) as wait:
            ndk.prepare(self.sdk, self.version)
        self.assertEqual(run.call_count, 2)
        for call in run.call_args_list:
            self.assertEqual(call.args[0], [
                str(self.manager), f"--sdk_root={self.sdk}", "--install", f"ndk;{self.version}"
            ])
            self.assertEqual(call.kwargs["stdin"], subprocess.DEVNULL)
            self.assertEqual(call.kwargs["timeout"], ndk.ATTEMPT_TIMEOUT_SECONDS)
        wait.assert_called_once_with(10)

    def test_wrong_revision_missing_compiler_and_false_success_do_not_pass(self):
        for version, compiler in [("27.0.0", True), (self.version, False)]:
            with self.subTest(version=version, compiler=compiler), tempfile.TemporaryDirectory() as tmp:
                sdk = Path(tmp).resolve()
                manager = sdk / "cmdline-tools/latest/bin/sdkmanager"
                manager.parent.mkdir(parents=True)
                manager.touch(mode=0o755)
                previous_package = self.package
                self.package = sdk / "ndk" / self.version
                try:
                    self.add_package(version, compiler)
                    with patch.object(ndk.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run, patch.object(
                        ndk.time, "sleep"
                    ) as wait:
                        with self.assertRaisesRegex(ValueError, "Could not install and verify"):
                            ndk.prepare(sdk, self.version)
                    self.assertEqual(run.call_count, 3)
                    self.assertEqual([c.args[0] for c in wait.call_args_list], [10, 20])
                finally:
                    self.package = previous_package

    def test_timeouts_exhaust_attempt_budget(self):
        with patch.object(ndk.subprocess, "run", side_effect=subprocess.TimeoutExpired("sdkmanager", 1)) as run, patch.object(
            ndk.time, "sleep"
        ):
            with self.assertRaisesRegex(ValueError, "Could not install and verify"):
                ndk.prepare(self.sdk, self.version)
        self.assertEqual(run.call_count, 3)

    def test_chooses_newest_in_root_and_rejects_escaped_manager(self):
        self.manager.unlink()
        outside = self.root / "sdkmanager"
        outside.touch(mode=0o755)
        self.manager.symlink_to(outside)
        for version in ("9.1", "19.0"):
            candidate = self.sdk / f"cmdline-tools/{version}/bin/sdkmanager"
            candidate.parent.mkdir(parents=True)
            candidate.touch(mode=0o755)
        expected = self.sdk / "cmdline-tools/19.0/bin/sdkmanager"
        self.assertEqual(ndk.sdkmanager_in(self.sdk), expected)

    def test_release_runs_ndk_preflight_after_bootstrap_and_before_signing(self):
        workflow = (ROOT / ".github/workflows/release-android.yml").read_text()
        boot = workflow.index("name: Bootstrap hardened Android runner")
        stage = workflow.index("      - name: Prepare pinned Android NDK")
        signing = workflow.index("      - name: Restore required release keystore")
        self.assertLess(boot, stage)
        self.assertLess(stage, signing)
        step = workflow[stage:signing]
        self.assertIn("run: python3 ../scripts/prepare_release_ndk.py", step)
        self.assertNotIn("continue-on-error", step)
        self.assertNotIn("secrets.", step)


if __name__ == "__main__":
    unittest.main()
