#!/usr/bin/env python3
"""Inventory packaged DEX and native binaries in an exact VirtHelm release APK."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import struct
import sys
import zipfile
import zlib

APK_LIMIT = 256 * 1024 * 1024
COMPONENT_LIMIT = 512 * 1024 * 1024
ENTRY_LIMIT = 20000
ABIS = ("arm64-v8a", "armeabi-v7a")
DEX = re.compile(r"classes(?:[2-9]|[1-9][0-9]+)?\.dex")
NATIVE = re.compile(r"lib/([^/]+)/([A-Za-z0-9_.+-]+\.so)")

VERSION_MARKER_LIMIT = 512
VERSION_MARKER = re.compile(
    r"META-INF/(?:androidx(?:\.[a-z0-9]+)+|kotlinx_coroutines)_[a-z0-9][a-z0-9.-]*\.version"
)
VERSION_VALUE = re.compile(rb"[0-9]+(?:\.[0-9]+){1,3}(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?(?:\r?\n)?")


def version_markers(archive, entries):
    """Read approved metadata only; never include arbitrary APK file contents."""
    result = {}
    for entry in entries:
        if entry.is_dir() or not VERSION_MARKER.fullmatch(entry.filename):
            continue
        if len(result) >= VERSION_MARKER_LIMIT:
            raise ValueError("APK exceeds the Android version marker count limit")
        if len(entry.filename) > 192:
            raise ValueError("APK exceeds the Android version marker name limit")
        value = None
        if 0 < entry.file_size <= 96:
            with archive.open(entry) as marker:
                raw = marker.read(97)
            if len(raw) == entry.file_size and VERSION_VALUE.fullmatch(raw):
                value = raw.rstrip(b"\r\n").decode("ascii")
        result[entry.filename] = value
    return result


def digest(stream, limit):
    sha = hashlib.sha256()
    size = 0
    while block := stream.read(min(1024 * 1024, limit - size + 1)):
        size += len(block)
        if size > limit:
            raise ValueError("File exceeds inventory byte limit")
        sha.update(block)
    return size, sha.hexdigest()


def check_native_header(component, abi):
    """Check the ELF class and machine, not just the ZIP directory label."""
    elf_class, machine, size, size_offset = {
        "arm64-v8a": (2, 183, 64, 52),  # ELFCLASS64, EM_AARCH64
        "armeabi-v7a": (1, 40, 52, 40),  # ELFCLASS32, EM_ARM
    }[abi]
    header = component.read(size)
    if (len(header) != size
            or header[:7] != b"\x7fELF" + bytes((elf_class, 1, 1))
            or struct.unpack_from("<HHI", header, 16) != (3, machine, 1)
            or struct.unpack_from("<H", header, size_offset)[0] != size):
        raise ValueError("APK native ELF header does not match the expected ABI")


def inventory(apk, expected_sha, expected_abi, *, include_version_markers=False):
    if not re.fullmatch(r"[0-9a-f]{64}", expected_sha):
        raise ValueError("Expected SHA-256 must be 64 lowercase hex digits")
    if expected_abi not in ABIS:
        raise ValueError("Expected ABI must be a supported release split")

    with apk.open("rb") as source:
        before = os.fstat(source.fileno())
        if not stat.S_ISREG(before.st_mode) or not 0 < before.st_size <= APK_LIMIT:
            raise ValueError("Expected a regular APK within the archive size limit")
        apk_size, apk_sha = digest(source, APK_LIMIT)
        if apk_sha != expected_sha:
            raise ValueError("APK SHA-256 does not match the expected release digest")
        source.seek(0)
        with zipfile.ZipFile(source) as archive:
            entries = archive.infolist()
            if len(entries) > ENTRY_LIMIT:
                raise ValueError("APK exceeds the entry limit")
            seen = set()
            selected = []
            kinds = set()
            for entry in entries:
                name = entry.orig_filename
                if name in seen or name != entry.filename:
                    raise ValueError("APK contains duplicate or invalid ZIP entry names")
                seen.add(name)
                if entry.is_dir():
                    continue
                if DEX.fullmatch(name):
                    kind = "dex"
                elif name.startswith("lib/"):
                    native = NATIVE.fullmatch(name)
                    if native is None or native.group(1) != expected_abi:
                        raise ValueError("APK native entry does not match the expected ABI layout")
                    kind = "native"
                else:
                    continue
                if entry.file_size <= 0:
                    raise ValueError("APK contains an empty executable component")
                kinds.add(kind)
                selected.append((entry, kind))

            if ("AndroidManifest.xml" not in seen or "classes.dex" not in seen
                    or kinds != {"dex", "native"}):
                raise ValueError("APK is missing its manifest, primary DEX, or native components")
            if sum(entry.file_size for entry, _ in selected) > COMPONENT_LIMIT:
                raise ValueError("APK exceeds the executable component size limit")
            components = []
            for entry, kind in sorted(selected, key=lambda pair: pair[0].filename):
                with archive.open(entry) as component:
                    if kind == "native":
                        check_native_header(component, expected_abi)
                        component.seek(0)
                    size, sha = digest(component, entry.file_size)
                if size != entry.file_size:
                    raise ValueError("APK component length does not match the archive")
                components.append(dict(path=entry.filename, kind=kind, size_bytes=size, sha256=sha))
            if include_version_markers:
                markers = version_markers(archive, entries)
        after = os.fstat(source.fileno())
        if (before.st_size, before.st_mtime_ns, before.st_ctime_ns) != (
                after.st_size, after.st_mtime_ns, after.st_ctime_ns):
            raise ValueError("APK changed during inventory")

    report = {
        "schema_version": 1,
        "scope": "packaged_dex_and_native_components",
        "apk": {"sha256": apk_sha, "size_bytes": apk_size, "abi": expected_abi},
        "components": components,
    }
    if include_version_markers:
        report["android_version_markers"] = markers
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("--sha256", required=True, help="Trusted expected GitHub release digest")
    parser.add_argument("--abi", choices=ABIS, required=True)
    args = parser.parse_args()
    try:
        report = inventory(args.apk, args.sha256, args.abi)
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile,
            zipfile.LargeZipFile, zlib.error) as exc:
        print(f"APK component inventory failed: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
