#!/usr/bin/env python3
"""Assemble native, partial release-component evidence offline (not a standards SBOM)."""

import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import struct
import sys
import tempfile
import zipfile
import zlib

import apk_component_inventory as apk_inventory
import flutter_dependency_inventory as dart
from verify_release_apk import HEX_SHA, PACKAGE, VERSION

JSON_LIMIT = 4 * 1024 * 1024
LOCK_LIMIT = 1024 * 1024
DIRECTORY_LIMIT = 2 * 1024 * 1024
PACKAGE_LIMIT = 4096
EDGE_LIMIT = 32768
REDACTED_ERROR = "Release component evidence rejected; check release identity, input digests, formats and limits."


def require(value):
    if not value:
        raise ValueError("Invalid or unsupported evidence")


def fields(obj, names):
    require(type(obj) is dict and set(obj) == set(names.split()))


def hexdigest(value):
    return isinstance(value, str) and HEX_SHA.fullmatch(value)


@contextmanager
def regular(path, limit):
    # Do not wait indefinitely on a FIFO. Validate the opened file, not just its name.
    require(stat.S_ISREG(path.stat().st_mode))
    flags = os.O_RDONLY | getattr(os, "O_NONBLOCK", 0) | getattr(os, "O_BINARY", 0)
    with os.fdopen(os.open(path, flags), "rb") as stream:
        def stamp(info):
            require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= limit)
            return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns

        initial = stamp(os.fstat(stream.fileno()))
        require(stamp(path.stat()) == initial)
        yield stream
        require(stamp(os.fstat(stream.fileno())) == stamp(path.stat()) == initial)


def read_bytes(path, limit):
    with regular(path, limit) as stream:
        content = stream.read(limit + 1)
        require(0 < len(content) <= limit)
        return content


def pairs(items):
    result = {}
    for key, value in items:
        require(key not in result)
        result[key] = value
    return result


def pinned_json(path, expected, limit):
    require(hexdigest(expected))
    data = read_bytes(path, limit)
    require(hashlib.sha256(data).hexdigest() == expected)
    # Integer-only schemas. Never accept non-standard NaN/Infinity or float aliases.
    def reject(_):
        raise ValueError("Only bounded integers are supported")

    def integer(s):
        require(len(s) <= 10)
        return int(s)

    return json.loads(data.decode("utf-8"), object_pairs_hook=pairs,
                      parse_constant=reject, parse_float=reject, parse_int=integer)


def check_identity(identity, args):
    fields(identity, "schema_version file apk_sha256 manifest_sha256 signer_sha256 "
                     "package version_name version_code abi application_policy")
    require(type(identity["schema_version"]) is int and identity["schema_version"] == 2)
    require(identity["file"] == f"VirtHelm-v{args.version}-{args.abi}.apk")
    require(identity["package"] == PACKAGE and identity["version_name"] == args.version)
    require(type(identity["version_code"]) is int and identity["version_code"] == args.version_code)
    require(identity["abi"] == args.abi and identity["apk_sha256"] == args.apk_sha256)
    require(hexdigest(identity["manifest_sha256"]) and hexdigest(identity["signer_sha256"]))
    policy = identity["application_policy"]
    fields(policy, "allow_backup uses_cleartext_traffic debuggable test_only network_security_config_declared")
    require(all(v is False for v in policy.values()))


def validate_source(source, lock, version):
    fields(source, "schema scope app sdk_versions pubspec_lock_sha256 packages")
    require(type(source["schema"]) is int and source["schema"] == 1
            and source["scope"] == "resolved_flutter_source_dependencies")
    require(source["pubspec_lock_sha256"] == hashlib.sha256(lock).hexdigest())
    app = source["app"]
    fields(app, "name version runtime_direct development_direct")
    require(app["name"] == "virthelm" and isinstance(app["version"], str)
            and re.fullmatch(re.escape(version) + r"\+(?:0|[1-9][0-9]{0,8})", app["version"]))
    sdks = source["sdk_versions"]
    fields(sdks, "Dart Flutter")
    packages = source["packages"]
    require(type(packages) is list and 0 < len(packages) < PACKAGE_LIMIT)

    def names(values):
        require(type(values) is list and len(values) <= PACKAGE_LIMIT)
        require(all(type(n) is str and len(n) <= 128 and dart.PACKAGE.fullmatch(n) for n in values))
        return values

    runtime, dev = names(app["runtime_direct"]), names(app["development_direct"])
    root = dict(name="virthelm", version=app["version"], kind="root", source="root",
                directDependencies=runtime, devDependencies=dev, dependencies=runtime + dev)
    rows = [root]
    edges = len(runtime) + len(dev)
    for package in packages:
        fields(package, "name version kind source dependencies scope")
        names([package["name"]])
        edges += len(names(package["dependencies"]))
        require(edges <= EDGE_LIMIT)
        rows.append({k: v for k, v in package.items() if k != "scope"})

    # Rebuild, rather than trusting supplied labels/edges; also checks reachability,
    # source kinds, SDKs, and versions. The independently pinned report specifies
    # the SDKs observed during source resolution, not SDKs discovered in the APK.
    raw = dict(root="virthelm", packages=rows,
               sdks=[dict(name=k, version=v) for k, v in sdks.items()])
    canonical = dart.project(raw, lock, sdks["Flutter"])
    require(canonical == source)
    return {k: canonical[k] for k in ("app", "sdk_versions", "pubspec_lock_sha256", "packages")}


def copy_apk(source, snapshot, expected_sha256, *, limit):
    """Copy at most the limit and hash the bytes that the parser will receive."""
    copied = 0
    sha = hashlib.sha256()
    while block := source.read(min(1024 * 1024, limit - copied + 1)):
        copied += len(block)
        require(copied <= limit)
        require(snapshot.write(block) == len(block))
        sha.update(block)
    require(copied > 0 and sha.hexdigest() == expected_sha256)
    snapshot.seek(0)


def bounded_directory(stream):
    # Check the small, single-disk, classic directory *before* ZipFile allocates
    # one object per entry. Our release split profile intentionally rejects archive
    # comments/extra directory records, alternate decompressors, and encrypted entries.
    size = stream.seek(0, os.SEEK_END)
    require(size >= 22)
    stream.seek(-22, os.SEEK_END)
    sig, disk, start, local, count, length, offset, comment = struct.unpack("<4s4H2IH", stream.read(22))
    require(sig == b"PK\x05\x06" and disk == start == comment == 0
            and 0 < local == count <= apk_inventory.ENTRY_LIMIT
            and 0 < length <= DIRECTORY_LIMIT and offset + length == size - 22)
    if size >= 42:
        stream.seek(-42, os.SEEK_END)
        require(stream.read(4) != b"PK\x06\x07")  # No alternate ZIP64 directory.
    stream.seek(offset)
    record = stream.read(length)
    p = 0
    for _ in range(count):
        require(p + 46 <= len(record) and record[p:p+4] == b"PK\x01\x02")
        flags, method = struct.unpack_from("<HH", record, p + 8)
        require(not flags & 1 and method in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED))
        compressed, uncompressed = struct.unpack_from("<II", record, p + 20)
        n, e, c, disk_start = struct.unpack_from("<4H", record, p + 28)
        local_offset = struct.unpack_from("<I", record, p + 42)[0]
        require(0 < n <= 1024 and disk_start == 0 and local_offset < offset
                and 0xFFFFFFFF not in (compressed, uncompressed))
        extra = p + 46 + n
        extra_end = extra + e
        p = extra_end + c
        require(p <= length)
        while extra < extra_end:
            require(extra + 4 <= extra_end)
            kind, extra_size = struct.unpack_from("<HH", record, extra)
            require(kind != 0x0001)  # No ZIP64 entry overrides.
            extra += 4 + extra_size
        require(extra == extra_end)
    require(p == length)
    stream.seek(0)


class OpenedArtifact:
    """Let the existing inventory reopen the *same* descriptor without a path race."""
    def __init__(self, stream):
        self.stream = stream

    def open(self, mode):
        require(mode == "rb")
        self.stream.seek(0)
        return os.fdopen(os.dup(self.stream.fileno()), mode)


def assemble(args):
    require(hexdigest(args.apk_sha256) and VERSION.fullmatch(args.version)
            and 1 <= args.version_code <= 2100000000)
    identity = pinned_json(args.identity, args.identity_sha256, 8192)
    check_identity(identity, args)
    source = validate_source(pinned_json(args.source, args.source_sha256, JSON_LIMIT),
                             read_bytes(args.lock, LOCK_LIMIT), args.version)
    # Parse only our own private copy. A shared descriptor alone does not
    # prevent a writer from changing the original inode between hash and parse.
    with regular(args.apk, apk_inventory.APK_LIMIT) as source_apk:
        with tempfile.TemporaryDirectory(prefix="virthelm-release-evidence-") as directory:
            with tempfile.TemporaryFile(mode="w+b", buffering=0, dir=directory) as snapshot:
                copy_apk(source_apk, snapshot, args.apk_sha256, limit=apk_inventory.APK_LIMIT)
                bounded_directory(snapshot)
                observed = apk_inventory.inventory(
                    OpenedArtifact(snapshot), args.apk_sha256, args.abi,
                    include_version_markers=True,
                )
    rows = observed["components"]
    require(len(rows) <= 1024 and all(len(row["path"]) <= 192 for row in rows))
    native = {r["path"] for r in rows if r["kind"] == "native"}
    require({f"lib/{args.abi}/libflutter.so", f"lib/{args.abi}/libapp.so"} <= native)
    return {
        "format": "virthelm.partial-component-evidence.v1",
        "release": {k: identity[k] for k in ("package", "version_name", "version_code", "abi",
                                             "apk_sha256", "manifest_sha256", "signer_sha256")},
        "evidence_inputs": {"identity_report_sha256": args.identity_sha256,
                            "source_report_sha256": args.source_sha256},
        "observed_in_apk": {
            "size_bytes": observed["apk"]["size_bytes"], "executables": rows,
            "android_version_markers": [{"path": name, "declared_version": value}
                                        for name, value in sorted(observed["android_version_markers"].items())],
        },
        "resolved_in_source": source,
        "not_established": ["complete_component_coverage", "source_to_apk_provenance",
                            "dart_package_presence_in_apk", "android_marker_code_attribution",
                            "gradle_or_native_dependency_graph", "licenses", "vulnerability_status"],
    }


class RedactedParser(argparse.ArgumentParser):
    def error(self, message):
        self.exit(2, "Invalid release evidence arguments; use --help for usage.\n")


def main():
    parser = RedactedParser(description=__doc__, allow_abbrev=False)
    for name in ("apk", "identity", "source", "lock"):
        parser.add_argument(name, type=Path)
    for name in ("apk-sha256", "identity-sha256", "source-sha256", "version"):
        parser.add_argument("--" + name, required=True)
    parser.add_argument("--abi", required=True, choices=apk_inventory.ABIS)
    parser.add_argument("--version-code", required=True, type=int)
    args = parser.parse_args()
    try:
        report = assemble(args)
    except (OSError, ValueError, TypeError, RuntimeError, zipfile.BadZipFile,
            zipfile.LargeZipFile, zlib.error, struct.error, EOFError, OverflowError):
        print(REDACTED_ERROR, file=sys.stderr)
        return 1
    print(json.dumps(report, indent=2, sort_keys=True, allow_nan=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
