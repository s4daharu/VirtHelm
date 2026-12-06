# Require packaged application policy before publishing a prerelease

VirtHelm 0.1.195 runs the [compiled APK policy check](237-validation-compiled-apk-policy.md)
on both signed variants in the existing release verification step. The
offline verifier and hosted workflow use the same implementation. A failed
policy check on either variant stops the verification step before it writes
the release checksums or hands APK paths to publication.

This does not change app settings, signing credentials, release permissions,
workflow triggers or stable promotion. The existing signature and ABI
checks still run. The new gate checks packaged declarations for backup,
cleartext, debug/test-only mode and network policy override; this is not a
physical-device test of runtime privacy.

The offline workflow fixture runs the real shell block and shows both
valid splits reach the checksum step, while unsafe flags on either split
produce no publication outputs. The signed manifest parser also has
standalone synthetic and real-artifact checks.
