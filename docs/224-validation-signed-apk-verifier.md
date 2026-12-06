# Verify a downloaded signed APK offline

VirtHelm 0.1.181 adds a read-only release verification command. First
check the release tag against the intended Git commit and successful CI.
Get the APK and checksum file SHA-256 digests from the assets on that exact
release. Obtain the expected signing certificate's SHA-256 independently
of the APK being checked. Do not take your trust inputs from the file
being verified.

```sh
python3 scripts/verify_release_apk.py "$APK" "$CHECKSUM_FILE" \
  --apk-sha256 "$TRUSTED_APK_SHA256" \
  --manifest-sha256 "$TRUSTED_CHECKSUM_FILE_SHA256" \
  --signer-sha256 "$TRUSTED_CERTIFICATE_SHA256" \
  --version "$VERSION" --version-code "$VERSION_CODE" --abi arm64-v8a \
  --build-tools "$ANDROID_HOME/build-tools/$BUILD_TOOLS_VERSION"
```

Use `armeabi-v7a` for the 32-bit release and supply its own APK digest and
version code. The verifier requires the checksum file to name both expected
splits exactly once. For the selected APK it checks the bytes against the
trusted asset digest and the matching checksum entry; verifies required
Flutter native library paths in exactly the expected ABI; and runs the
installed SDK's `apksigner` and `aapt` to verify the signer, package,
version name and version code. Since 0.1.194 it also checks the
[packaged application flags](237-validation-compiled-apk-policy.md).
A successful check emits deterministic JSON with schema version 2. Failure returns a nonzero status and no report. The command does not
install an APK, contact GitHub, read signing keys, change the release workflow,
or certify the release.

The exact [0.1.178 signed prerelease](https://github.com/s4daharu/VirtHelm/releases/tag/v0.1.178-build-646)
was checked twice for each split (ARM64 code 2647, ARMv7 code 1647); each
split produced byte-identical reports. Synthetic tests reject malformed or
mismatched checksums, wrong signer/count, wrong package/version/code and
unexpected native components. This supplies one artifact verification
step in REL-01, not a full software bill of materials, provenance
attestation or independent security/device review.
