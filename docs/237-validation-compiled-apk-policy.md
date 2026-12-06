# Verify packaged Android application flags

VirtHelm 0.1.194 extends the offline [signed APK verifier](224-validation-signed-apk-verifier.md)
to read the compiled Android manifest with the installed SDK's `aapt`.
It requires explicit false values for application-level backup and
cleartext traffic and rejects debug/test-only flags or an unreviewed
network security configuration override. Missing or unresolved required
flags, duplicate application declarations and unrelated nested attributes
do not satisfy the check.

Successful JSON reports now use schema version 2 and include
`application_policy`. The existing signer, package, version, architecture
and independent asset/checksum digest requirements are unchanged.
Both signed 0.1.193 APKs (build 661, ARM64 code 2662 and ARMv7 code 1662)
passed with Android build-tools 37.0.0. Synthetic tests cover missing,
enabled, indirect and wrong-scope declarations.

This adds local artifact evidence for REL-01 and part of AC-12.
It changes no runtime settings or release workflow, and does not prove
device-to-device transfer behavior, secure-storage implementation,
network enforcement, or physical-device/security acceptance.
