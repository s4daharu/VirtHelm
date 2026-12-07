# Compare packaged Android library version markers

For a release review, first verify both downloaded signatures and
release digests with the [signed APK verifier](224-validation-signed-apk-verifier.md).
Then compare the AndroidX and Kotlin coroutines version strings carried
inside those exact APKs:

```sh
python3 scripts/apk_android_version_markers.py arm64.apk armv7.apk \
  --arm64-sha256 "$TRUSTED_ARM64_SHA256" \
  --armv7-sha256 "$TRUSTED_ARMV7_SHA256" > android-version-markers.json
```

The command checks the exact digests and existing executable-layout and
ELF ABI rules before reading bounded, allowlisted version files. The
report distinguishes matched values, different versions, split-only
markers and unrecognized values. Unknown values are identified by the
marker path, never copied into the report or counted as matches. An empty
comparison is unavailable, not a pass. Unreadable APKs, invalid digests,
and duplicate ZIP names fail without a JSON report.

Both independently verified [0.1.245 build 713 splits](https://github.com/s4daharu/VirtHelm/releases/tag/v0.1.245-build-713)
contained 61 recognized marker paths. Sixty versions matched across the
splits, with no split-only markers. The value at
`META-INF/androidx.arch.core_core-runtime.version` was not a version
string in either APK. The comparison correctly reports partial evidence.

These strings are claims embedded in the APK, not proof that their code
or declared versions are present. This complements the [executable
inventory](210-validation-apk-component-inventory.md) and [Flutter source
inventory](207-validation-flutter-dependency-inventory.md). It does not
establish a complete SBOM, Gradle dependency graph, license audit or
vulnerability scan, and does not change release publishing or signing.
