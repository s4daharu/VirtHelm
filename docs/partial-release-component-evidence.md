# Build a partial release component report offline

Use this reviewer tool to answer two different questions about **one** VirtHelm release split: which executable files and selected library version markers are visible in the APK, and which Dart packages were resolved in the corresponding source checkout? A native JSON format keeps those answers separate. This is not a CycloneDX or SPDX document, a complete SBOM, or a release gate.

## Prepare the evidence

1. Select the release tag, its checked source revision, and the intended APK split. Keep the asset's independently trusted SHA-256, ABI, version name and **split-specific Android version code**. Do not use the source pubspec's build suffix as the Android code.
2. Run the [signed APK verifier](224-validation-signed-apk-verifier.md) on this exact APK, with the independently trusted release asset/checksum digests, signing certificate, and local Android SDK tools. Save its successful schema-2 JSON as `identity.json`. Never replace a failed verification with a hand-written report.
3. In the checked source revision, use the pinned Flutter SDK and unchanged lockfile to generate the [resolved Dart source inventory](207-validation-flutter-dependency-inventory.md). Save the successful JSON as `resolved.json` and retain that checkout's `app/pubspec.lock`. The checkout does not need to be the working directory when assembling the report.
4. Record the SHA-256 digests of those **trusted producer outputs at creation**. If inputs are transferred, carry those pins through an independently trusted channel. Calculating fresh pins from untrusted files at the point of consumption does not establish authenticity. The evidence producer must establish the source revision's relationship with the release; this CLI does not prove build provenance.

## Assemble

```sh
python3 scripts/release_component_evidence.py \
  "$APK" identity.json resolved.json "$RELEASE_CHECKOUT/app/pubspec.lock" \
  --apk-sha256 "$TRUSTED_APK_SHA256" --identity-sha256 "$IDENTITY_REPORT_SHA256" \
  --source-sha256 "$SOURCE_REPORT_SHA256" --version "$VERSION" \
  --version-code "$SPLIT_VERSION_CODE" --abi arm64-v8a > components-arm64.json
```

For ARMv7, rerun with `--abi armeabi-v7a`, that APK and its own identity report, pins and version code. The assembler uses Python's standard library only. It never runs SDK tools or anything inside the APK, downloads packages, reads keys, signs, installs, changes CI, or publishes. It consumes the earlier verifier's result rather than rechecking the signature. Success is deterministic JSON; on any error it exits nonzero with no JSON. Discard failed or empty redirected output.

## Read the report

- `release` and `evidence_inputs`: expected split, package, version name/code, artifact/signing/checksum evidence and the input report fingerprints. The APK is streamed into a private temporary copy (up to 256 MiB); only the bytes matching the trusted digest and pinned identity reach the archive parser. Changes detected in the source APK during the read fail closed; the private copy is removed on exit. No local filenames or paths are emitted.
- `observed_in_apk.executables`: [selected packaged DEX/native archive entries](210-validation-apk-component-inventory.md), their sizes and SHA-256; native ELF ABI checked. One DEX can contain many packages. This is not a library-to-binary mapping.
- `observed_in_apk.android_version_markers`: [allowlisted embedded marker paths](284-validation-android-version-markers.md) and their declared versions. A null value means an unrecognized version; an empty list means no recognized marker path was observed. Neither proves any library or version is absent, and a marker is not proof its matching code executes.
- `resolved_in_source`: lockfile SHA-256, source app and SDK versions, package names/versions and **source graph** edges. `runtime` means reachable from a regular source dependency; `development` means reachable only through development dependencies. Neither means “packaged in this APK.” SDKs are from the source report, not extracted from native code.
- `not_established`: explicit unknowns, including component completeness, source-to-APK provenance, Dart package presence in the APK, Gradle/native dependency graphs, licenses and vulnerability status. No PURLs, license IDs, guessed binary relationships, signing attestation or finding of “no vulnerabilities” is generated.

Only the current canonical producer shapes are supported. The archive must have a classic, single-disk central directory with no ZIP64 directory or entry overrides and no archive comment, using stored/deflated entries; the directory is capped at 2 MiB and 20,000 entries. This is a bounded parsing profile, not a validation of every local ZIP record. Existing executable inventory/marker byte and ABI limits also apply. Input identity JSON is bounded to 8 KiB, source JSON to 4 MiB, source dependency edges to 32,768, and the lockfile to 1 MiB. Unknown formats, duplicate keys, unrecognized schemas, changed digests/lockfile, inconsistent scopes, wrong split or version, and corrupt or oversized evidence fail closed instead of emitting a partial success. This is opt-in tooling, not a change to the app or its release process.

Run the synthetic, socket-free tests from the repository root:

```sh
python3 -m unittest discover -s scripts/tests -p test_release_component_evidence.py -v
```
