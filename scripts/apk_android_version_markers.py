#!/usr/bin/env python3
"""Compare packaged AndroidX and Kotlin coroutines version markers across APK splits."""

import argparse
import json
from pathlib import Path
import sys
import zipfile
import zlib

from apk_component_inventory import ABIS, inventory


def split_report(report):
    markers = report["android_version_markers"]
    return {
        "apk": report["apk"],
        "versions": {name: value for name, value in markers.items() if value is not None},
        "unrecognized_values": sorted(name for name, value in markers.items() if value is None),
    }


def compare(arm64, arm64_sha256, armv7, armv7_sha256):
    reports = {
        abi: inventory(apk, sha, abi, include_version_markers=True)
        for abi, apk, sha in zip(ABIS, (arm64, armv7), (arm64_sha256, armv7_sha256), strict=True)
    }
    first, second = (report["android_version_markers"] for report in reports.values())
    shared = first.keys() & second.keys()
    left_only = sorted(first.keys() - second.keys())
    right_only = sorted(second.keys() - first.keys())
    differences = [
        {"entry": name, ABIS[0]: first[name], ABIS[1]: second[name]}
        for name in sorted(shared) if first[name] != second[name]
    ]
    matched = sum(first[name] is not None and first[name] == second[name] for name in shared)
    if left_only or right_only or differences:
        status = "differs"
    elif not matched:
        status = "unavailable"
    elif None in first.values() or None in second.values():
        status = "partial"
    else:
        status = "matching"
    return {
        "schema_version": 1,
        "scope": "packaged_androidx_and_kotlinx_coroutines_version_markers",
        "splits": {abi: split_report(report) for abi, report in reports.items()},
        "comparison": {
            "status": status,
            "matching_versions": matched,
            "arm64_only": left_only,
            "armv7_only": right_only,
            "differences": differences,
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("arm64", type=Path)
    parser.add_argument("armv7", type=Path)
    parser.add_argument("--arm64-sha256", required=True, help="Trusted exact ARM64 release digest")
    parser.add_argument("--armv7-sha256", required=True, help="Trusted exact ARMv7 release digest")
    args = parser.parse_args()
    try:
        report = compare(args.arm64, args.arm64_sha256, args.armv7, args.armv7_sha256)
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error) as exc:
        print(f"APK version marker comparison failed: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
