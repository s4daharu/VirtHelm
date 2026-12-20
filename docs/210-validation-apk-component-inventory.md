# Signed APK executable component inventory

VirtHelm 0.1.167 adds an offline release-review command for REL-01. Start
with a downloaded release APK, its SHA-256 from the exact GitHub release,
and the expected ABI. Verify the release tag, APK signature against the
known release certificate, package identity and version independently with
the [offline signed APK verifier](224-validation-signed-apk-verifier.md).

```sh
python3 scripts/apk_component_inventory.py path/to/VirtHelm-arm64-v8a.apk \
  --sha256 "$EXPECTED_RELEASE_SHA256" --abi arm64-v8a > arm64-components.json
```

For the 32-bit split, use `--abi armeabi-v7a`. A successful JSON report
names the exact APK digest, size and selected split and lists each packaged
DEX file and native library by archive path, uncompressed size and SHA-256.
The tool does not install, execute or extract anything from the APK. It
rejects an unexpected APK digest, mismatched native layout, duplicate ZIP
names, unreadable components, and files over its inventory limits.
Beginning in 0.1.237, it checks both native **archive paths** and the
little-endian ELF shared-object class and machine. ARM64 must be
ELF64/AArch64; ARMv7 must be ELF32/ARM. This is a header check, not loader,
instruction-set, or runtime compatibility validation. If a command fails,
discard its output rather than treating it as an empty inventory.

Compare component digests for the *same ABI* across releases to distinguish
added, removed and changed executable files. Build changes can alter these
digests without changing dependencies, and DEX can combine many libraries
into a single file. This report complements the
[Flutter source dependency inventory](207-validation-flutter-dependency-inventory.md);
it is not a full APK SBOM, Maven dependency graph, binary provenance,
signature validation, license list, or vulnerability scan. The signed
release workflow reuses the ELF header check before publication without
adding any permissions.

For version strings shipped by selected libraries, see the [Android
version marker comparison](284-validation-android-version-markers.md).

## Verified baseline

Both APKs from [0.1.166 build 634](https://github.com/s4daharu/VirtHelm/releases/tag/v0.1.166-build-634)
were checked against their published GitHub asset digests, verified with the
expected signing certificate, and identified as `com.s4daharu.virthelm`
0.1.166 (2635 on ARM64, 1635 on ARMv7). Repeating the inventory gave
byte-identical JSON for each APK. An independent ZIP listing and byte
comparison matched every reported path, size and digest. Both contained
one DEX with the same digest and four native libraries under their
respective ABI:
`libapp.so`, `libdartjni.so`, `libdatastore_shared_counter.so`, and
`libflutter.so`. Offline tests cover deterministic output, excluded asset
data, wrong digests and ABI, duplicate and incomplete layouts, limits, and
corrupted component data. Full dependency attribution and independent
release review remain open.

For one split plus a separately scoped Dart source inventory, see the [partial release component report](partial-release-component-evidence.md).
