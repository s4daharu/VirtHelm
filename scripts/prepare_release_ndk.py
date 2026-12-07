"""Prepare the pinned Flutter NDK on the hosted Linux Android release runner."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import time


FLUTTER_EXTENSION = (
    "packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
)
MAX_ATTEMPTS = 3
ATTEMPT_TIMEOUT_SECONDS = 220


def required_revision(flutter: Path, gradle: Path) -> str:
    setting = r"(?m)^\s*ndkVersion\s*=\s*flutter\.ndkVersion\s*$"
    if len(re.findall(setting, gradle.read_text(encoding="utf-8"))) != 1:
        raise ValueError("Generated Android runner no longer uses flutter.ndkVersion.")
    extension = flutter.resolve().parent.parent / FLUTTER_EXTENSION
    matches = re.findall(
        r'^\s*val ndkVersion\s*:\s*String\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"\s*$',
        extension.read_text(encoding="utf-8"),
        flags=re.MULTILINE,
    )
    if len(matches) != 1:
        raise ValueError("Could not determine the pinned Flutter NDK revision.")
    return matches[0]


def valid_install(root: Path, revision: str) -> bool:
    ndk = root / "ndk" / revision
    try:
        properties = (ndk / "source.properties").read_text(encoding="utf-8")
    except (OSError, UnicodeError):
        return False
    revisions = re.findall(r"(?m)^Pkg\.Revision\s*=\s*(\S+)\s*$", properties)
    if revisions != [revision]:
        return False
    clang = ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
    return clang.is_file() and os.access(clang, os.X_OK)


def sdkmanager_in(root: Path) -> Path:
    tools = root / "cmdline-tools"
    candidates = [tools / "latest/bin/sdkmanager"]
    versions = [p for p in tools.iterdir() if re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", p.name)]
    for version in sorted(
        versions, key=lambda p: tuple(map(int, p.name.split("."))), reverse=True
    ):
        candidates.append(version / "bin/sdkmanager")
    for path in candidates:
        if path.is_file() and path.resolve().is_relative_to(tools) and os.access(path, os.X_OK):
            return path
    raise ValueError("Android SDK command-line tools do not provide sdkmanager.")


def prepare(root: Path, revision: str) -> None:
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", revision):
        raise ValueError("Invalid Android NDK revision.")
    if valid_install(root, revision):
        print(f"Android NDK {revision} is already installed and checked.", flush=True)
        return
    sdkmanager = sdkmanager_in(root)
    for attempt in range(1, MAX_ATTEMPTS + 1):
        print(f"Install Android NDK {revision} (attempt {attempt}/{MAX_ATTEMPTS}).", flush=True)
        try:
            install = subprocess.run(
                [str(sdkmanager), f"--sdk_root={root}", "--install", f"ndk;{revision}"],
                stdin=subprocess.DEVNULL,
                timeout=ATTEMPT_TIMEOUT_SECONDS,
                check=False,
            )
        except subprocess.TimeoutExpired:
            print("Android NDK installation timed out.", flush=True)
        else:
            if install.returncode == 0 and valid_install(root, revision):
                print(f"Android NDK {revision} installation checked.", flush=True)
                return
            print(
                f"Android NDK not verified (sdkmanager exit {install.returncode}).",
                flush=True,
            )
        if attempt < MAX_ATTEMPTS:
            time.sleep(10 * attempt)
    raise ValueError(f"Could not install and verify Android NDK {revision}.")


def main() -> int:
    flutter = shutil.which("flutter")
    sdk = os.environ.get("ANDROID_HOME")
    if not flutter or not sdk:
        raise ValueError("Flutter and ANDROID_HOME are required on the release runner.")
    root = Path(sdk).resolve(strict=True)
    revision = required_revision(Path(flutter), Path("android/app/build.gradle.kts"))
    prepare(root, revision)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, UnicodeError, ValueError) as error:
        raise SystemExit(f"Android NDK setup failed: {error}") from error
