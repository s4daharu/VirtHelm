#!/usr/bin/env python3
"""Check a downloaded VirtHelm APK against independently trusted release inputs."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import stat
import subprocess
import sys
import zipfile
import zlib

from apk_component_inventory import ABIS, inventory

PACKAGE = "com.s4daharu.virthelm"
MANIFEST_LIMIT = 4096
HEX_SHA = re.compile(r"[a-f0-9]{64}")
VERSION = re.compile(r"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}")
SIGNER = re.compile(
    r"^(?:Signer #([0-9]+)|V(?:2|3(?:\.1|\.2)?) Signer:) certificate SHA-256 digest: "
    r"([A-Fa-f0-9]{64})$", re.MULTILINE,
)
PACKAGE_LINE = re.compile(
    r"^package: name='([^']+)' versionCode='([0-9]+)' versionName='([^']+)'(?: |$)",
    re.MULTILINE,
)

APPLICATION_FLAGS = {
    "allowBackup": "01010280",
    "usesCleartextTraffic": "010104ec",
    "debuggable": "0101000f",
    "testOnly": "01010272",
    "networkSecurityConfig": "01010527",
}
FALSE_ANDROID_BOOLEAN = "(type 0x12)0x0"
ELEMENT = re.compile(r"([ ]*)E: ([^ ]+)(?: .*)?")
ATTRIBUTE = re.compile(r"([ ]*)A: ([^ (=:]+:)?([^ (=]+)(?:\(0x([0-9a-f]{8})\))?=(.*)")


def checked_manifest(path, expected_sha, version):
    if not path.is_file():
        raise ValueError("Expected a regular release checksum file")
    with path.open("rb") as source:
        data = source.read(MANIFEST_LIMIT + 1)
    if len(data) > MANIFEST_LIMIT:
        raise ValueError("Release checksum file exceeds its size limit")
    if hashlib.sha256(data).hexdigest() != expected_sha:
        raise ValueError("Checksum file does not match the trusted release digest")
    expected_names = {f"VirtHelm-v{version}-{abi}.apk" for abi in ABIS}
    checksums = {}
    for line in data.decode("ascii").splitlines():
        match = re.fullmatch(r"([a-f0-9]{64})  ([A-Za-z0-9._-]+)", line)
        if match is None:
            raise ValueError("Malformed release checksum line")
        checksum, name = match.groups()
        if name not in expected_names or name in checksums:
            raise ValueError("Unexpected or duplicate release checksum entry")
        checksums[name] = checksum
    if checksums.keys() != expected_names:
        raise ValueError("Release checksum file must list both expected splits")
    return checksums


def check_signer(report, expected):
    counts = re.findall(r"^Number of signers: ([0-9]+)$", report, re.MULTILINE)
    signers = SIGNER.findall(report)
    if (counts != ["1"] or {value.lower() for _, value in signers} != {expected}
            or any(number not in ("", "1") for number, _ in signers)):
        raise ValueError("APK must verify with exactly the expected release signer")


def check_package(report, version, code):
    if (len(re.findall(r"^package:", report, re.MULTILINE)) != 1
            or PACKAGE_LINE.findall(report) != [(PACKAGE, str(code), version)]):
        raise ValueError("APK package, version name or version code does not match")


def check_application_policy(report):
    """Check direct <application> declarations in SDK aapt's xmltree output."""
    lines = report.splitlines()
    namespace = "N: android=http://schemas.android.com/apk/res/android"
    if [line.strip() for line in lines if line.lstrip().startswith("N: android=")] != [namespace]:
        raise ValueError("APK Android manifest namespace was not recognized")
    elements = [(index, len(match[1]), match[2])
                for index, line in enumerate(lines) if (match := ELEMENT.fullmatch(line))]
    roots = [element for element in elements if element[2] == "manifest"]
    applications = [element for element in elements if element[2] == "application"]
    if len(roots) != 1 or len(applications) != 1:
        raise ValueError("APK must contain exactly one manifest and application")
    root_index, root_depth, _ = roots[0]
    app_index, app_depth, _ = applications[0]
    if (elements[0] != roots[0] or app_depth != root_depth + 2
            or app_index <= root_index
            or any(depth <= root_depth for index, depth, _ in elements if index > root_index)):
        raise ValueError("APK application is not a direct child of its manifest")

    known_ids = {value: name for name, value in APPLICATION_FLAGS.items()}
    flags = {}
    for line in lines[app_index + 1:]:
        if not line.startswith(" " * (app_depth + 2) + "A: "):
            break
        match = ATTRIBUTE.fullmatch(line)
        if match is None:
            raise ValueError("Unrecognized APK application attribute")
        _, namespace_prefix, name, resource_id, value = match.groups()
        if name not in APPLICATION_FLAGS and resource_id not in known_ids:
            continue
        if (namespace_prefix != "android:" or APPLICATION_FLAGS.get(name) != resource_id
                or name in flags):
            raise ValueError("Ambiguous APK application privacy attribute")
        flags[name] = value

    for name in ("allowBackup", "usesCleartextTraffic"):
        if flags.get(name) != FALSE_ANDROID_BOOLEAN:
            raise ValueError(f"APK application must explicitly disable android:{name}")
    for name in ("debuggable", "testOnly"):
        if flags.get(name, FALSE_ANDROID_BOOLEAN) != FALSE_ANDROID_BOOLEAN:
            raise ValueError(f"APK application enables or does not resolve android:{name}")
    if "networkSecurityConfig" in flags:
        raise ValueError("APK application overrides the reviewed network security policy")
    return {
        "allow_backup": False,
        "uses_cleartext_traffic": False,
        "debuggable": False,
        "test_only": False,
        "network_security_config_declared": False,
    }


def _tool(tools, binary, *args):
    # The caller supplies a trusted, installed Android SDK build-tools folder.
    # Do not execute anything from the input APK or download a tool.
    command = [str((tools / binary).resolve(strict=True)), *map(str, args)]
    return subprocess.run(
        command, check=True, text=True, capture_output=True, timeout=60,
        encoding="utf-8",
    ).stdout


def check_packaged_policy(apk, tools):
    return check_application_policy(
        _tool(tools, "aapt", "dump", "xmltree", apk, "AndroidManifest.xml"),
    )


def _file_stamp(path):
    info = path.stat()
    if not stat.S_ISREG(info.st_mode):
        raise ValueError("Expected a regular APK file")
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def verify(apk, manifest, *, apk_sha, manifest_sha, signer_sha, version, code, abi, tools):
    if any(not HEX_SHA.fullmatch(value) for value in (apk_sha, manifest_sha, signer_sha)):
        raise ValueError("Expected SHA-256 digests must be 64 lowercase hex digits")
    if not VERSION.fullmatch(version) or not 1 <= code <= 2100000000 or abi not in ABIS:
        raise ValueError("Expected a VirtHelm version, valid Android version code and release ABI")
    expected_name = f"VirtHelm-v{version}-{abi}.apk"
    if apk.name != expected_name:
        raise ValueError("APK filename does not match the expected version and split")
    if checked_manifest(manifest, manifest_sha, version)[expected_name] != apk_sha:
        raise ValueError("APK checksum file entry differs from the trusted asset digest")
    apk = apk.resolve(strict=True)
    before = _file_stamp(apk)
    contents = inventory(apk, apk_sha, abi)
    native = {item["path"] for item in contents["components"] if item["kind"] == "native"}
    if not {f"lib/{abi}/libapp.so", f"lib/{abi}/libflutter.so"}.issubset(native):
        raise ValueError("APK is missing the expected Flutter native libraries")
    check_signer(_tool(tools, "apksigner", "verify", "--verbose", "--print-certs", apk), signer_sha)
    check_package(_tool(tools, "aapt", "dump", "badging", apk), version, code)
    policy = check_packaged_policy(apk, tools)
    if before != _file_stamp(apk):
        raise ValueError("APK changed during verification")
    return {
        "schema_version": 2,
        "application_policy": policy,
        "file": expected_name,
        "apk_sha256": apk_sha,
        "manifest_sha256": manifest_sha,
        "signer_sha256": signer_sha,
        "package": PACKAGE,
        "version_name": version,
        "version_code": code,
        "abi": abi,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--apk-sha256", required=True)
    parser.add_argument("--manifest-sha256", required=True)
    parser.add_argument("--signer-sha256", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--version-code", required=True, type=int)
    parser.add_argument("--abi", required=True, choices=ABIS)
    parser.add_argument("--build-tools", required=True, type=Path)
    args = parser.parse_args()
    try:
        report = verify(
            args.apk, args.manifest, apk_sha=args.apk_sha256,
            manifest_sha=args.manifest_sha256, signer_sha=args.signer_sha256,
            version=args.version, code=args.version_code, abi=args.abi,
            tools=args.build_tools,
        )
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error) as exc:
        print(f"Release APK verification failed: {exc}", file=sys.stderr)
        return 1
    except subprocess.SubprocessError:
        print("Release APK verification failed: Android SDK verifier did not complete successfully", file=sys.stderr)
        return 1
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
