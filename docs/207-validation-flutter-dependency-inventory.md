# Flutter source dependency inventory

VirtHelm 0.1.164 adds a reproducible inventory for the Dart/Flutter
portion of REL-01. It uses the pinned SDK's
[`dart pub deps --json`](https://dart.dev/tools/pub/cmd/pub-deps) graph
after the checked-in lockfile has been resolved. No new package or
release permission is required.

From a clean checkout with pinned Flutter on PATH:

```sh
bash scripts/bootstrap_android.sh
python3 scripts/flutter_dependency_inventory.py > /tmp/virthelm-flutter-dependencies.json
git diff --exit-code -- app/pubspec.lock
```

The JSON records the app version, SDK versions, SHA-256 of the unchanged
`app/pubspec.lock`, and exact resolved package names, versions and
dependency edges. Packages reachable from the root's regular dependencies
are labeled runtime; packages reachable only through development
dependencies are labeled development. Runtime here means a source
dependency, not proof that a package is bundled after tree-shaking.
The report omits local paths, registry details and executables.
Given the same lockfile and dependency graph, its ordering is stable.

Offline tests cover scope overlap, deterministic ordering, allowlisted
fields, mismatched SDK, malformed graphs and a lockfile changing during
generation. A report can be compared across releases, but it is neither
an APK-derived SBOM nor a license or vulnerability audit. Gradle/Maven,
native binaries, APK contents, signed attestations and independent
release verification remain separate gates.
