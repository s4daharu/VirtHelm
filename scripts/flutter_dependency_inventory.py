#!/usr/bin/env python3
"""Emit the resolved Dart package graph, not the contents of an APK."""

import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys


APP = Path(__file__).resolve().parents[1] / "app"
PACKAGE = re.compile(r"[a-z][a-z0-9_]*")
VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?")
KINDS = {"direct", "dev", "transitive"}
SOURCES = {"hosted", "sdk"}


def _require(condition, message):
    if not condition:
        raise ValueError(message)


def _names(values):
    _require(
        isinstance(values, list)
        and all(isinstance(v, str) and PACKAGE.fullmatch(v) for v in values),
        "Invalid package list.",
    )
    _require(len(values) == len(set(values)), "Duplicate package reference.")
    return sorted(values)


def _version(value):
    _require(
        isinstance(value, str) and len(value) <= 80 and VERSION.fullmatch(value),
        "Invalid package or SDK version.",
    )
    return value


def project(raw, lock, flutter_pin):
    """Select stable fields and label packages from the root's two edge sets."""
    _require(isinstance(raw, dict) and raw.get("root") == "virthelm",
             "Expected the VirtHelm app dependency graph.")
    packages = raw.get("packages")
    _require(isinstance(packages, list) and 1 < len(packages) <= 4096,
             "Invalid package graph size.")
    rows = {}
    for row in packages:
        _require(isinstance(row, dict), "Invalid package row.")
        name = _names([row.get("name")])[0]
        _require(name not in rows, "Duplicate package row.")
        kind, source = row.get("kind"), row.get("source")
        _require(
            (kind == source == "root" if name == "virthelm"
             else isinstance(kind, str) and kind in KINDS
             and isinstance(source, str) and source in SOURCES),
            "Unreviewed package kind or source.",
        )
        rows[name] = {
            "name": name,
            "version": _version(row.get("version")),
            "kind": kind,
            "source": source,
            "dependencies": _names(row.get("dependencies")),
        }
    root_source = next((row for row in packages if row.get("name") == "virthelm"), None)
    _require(root_source is not None, "App root is missing.")
    root = rows.pop("virthelm")
    direct = _names(root_source.get("directDependencies"))
    dev = _names(root_source.get("devDependencies"))
    _require(direct and not (set(direct) & set(dev))
             and set(root["dependencies"]) == set(direct + dev),
             "Root dependencies do not match runtime and development declarations.")
    _require(
        set(direct) == {n for n, row in rows.items() if row["kind"] == "direct"}
        and set(dev) == {n for n, row in rows.items() if row["kind"] == "dev"},
        "Declared and resolved direct dependency kinds differ.",
    )
    _require(all(set(row["dependencies"]) <= rows.keys() for row in rows.values()),
             "Dependency graph references a missing package.")

    def closure(seeds):
        pending = list(seeds)
        reached = set()
        while pending:
            name = pending.pop()
            if name not in reached:
                reached.add(name)
                pending.extend(rows[name]["dependencies"])
        return reached

    runtime = closure(direct)
    _require(runtime | closure(dev) == rows.keys(), "Unreachable package in graph.")
    _require(isinstance(raw.get("sdks"), list), "Missing SDK records.")
    sdks = {}
    for sdk in raw["sdks"]:
        _require(isinstance(sdk, dict) and sdk.get("name") in ("Dart", "Flutter")
                 and sdk["name"] not in sdks, "Invalid or duplicate SDK record.")
        sdks[sdk["name"]] = _version(sdk.get("version"))
    _require(set(sdks) == {"Dart", "Flutter"} and sdks["Flutter"] == flutter_pin,
             "The resolved Flutter SDK does not match app/.flutter-version.")

    return {
        "schema": 1,
        "scope": "resolved_flutter_source_dependencies",
        "app": {
            "name": root["name"],
            "version": root["version"],
            "runtime_direct": direct,
            "development_direct": dev,
        },
        "sdk_versions": sdks,
        "pubspec_lock_sha256": hashlib.sha256(lock).hexdigest(),
        "packages": [
            {**rows[name], "scope": "runtime" if name in runtime else "development"}
            for name in sorted(rows)
        ],
    }


def main():
    try:
        lock_path = APP / "pubspec.lock"
        if not (APP / ".dart_tool/package_config.json").is_file():
            raise ValueError("Run the repository bootstrap with pinned Flutter first.")
        lock = lock_path.read_bytes()
        pin = (APP / ".flutter-version").read_text(encoding="utf-8").strip()
        raw = subprocess.run(
            ["dart", "pub", "deps", "--json"], cwd=APP,
            check=True, capture_output=True, timeout=40,
        ).stdout
        _require(len(raw) <= 4 * 1024 * 1024, "Dependency graph output too large.")
        _require(lock == lock_path.read_bytes(), "Pub changed the lockfile; no report produced.")
        report = project(json.loads(raw), lock, pin)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        if isinstance(error, (OSError, subprocess.SubprocessError)):
            print("Cannot read the locked dependency graph. Check the pinned SDK and bootstrap.", file=sys.stderr)
        elif isinstance(error, (UnicodeError, json.JSONDecodeError)):
            print("Pub did not produce valid dependency JSON.", file=sys.stderr)
        else:
            print(str(error), file=sys.stderr)
        return 1
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
