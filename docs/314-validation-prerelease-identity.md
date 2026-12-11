# Prerelease candidate identity

## Purpose

This closes a release-tooling gap in REL-03/REL-05. A release tag, including a
rerun tag, must identify the commit used to build its assets. A private
handoff record can opt into checking that same Git identity and the expected
Android split codes rather than trusting the version name alone.

## Publication

The release job checks the actual checkout against its expected commit.
It resolves the exact remote tag (peeling annotated tags) before reusing it
and rechecks it before upload and before emitting download links. A tag that
is absent at the start can be created normally, but a missing tag after
creation, a lookup error, or a conflicting target stops publication. The
workflow does not move tags. The summary also requires the release API’s
SHA-256 for both APKs and the checksum manifest to match the local bytes.
A same-size asset with a different or missing digest does not earn a link.
As with other remote checks, this does not lock
the tag against concurrent changes by another operator.

## Acceptance

Use the [offline checker](294-validation-private-acceptance-record.md) with a
trusted local checkout containing the exact published tag. It compares the
tagged pubspec version and derives the Android build number from its base
plus the release run. Each split must use the offset from the pinned
[Flutter split-code implementation](https://github.com/flutter/flutter/blob/3.44.4/packages/flutter_tools/gradle/src/main/kotlin/FlutterPlugin.kt#L629-L638).
A rerun suffix identifies the attempt, not an increment to that number.
When recording an upgrade, the same local checks apply to the predecessor.
Always verify the APK and checksum for the specific published attempt,
because the build code alone cannot distinguish two attempts of one run.

The existing metadata-only mode remains usable offline without Git. Neither
mode approves a release or establishes physical Android, independent security
review, live Proxmox VE/Backup Server ACL or live mutation evidence. This
change does not enable restore, console, automatic app lock or saved PBS
profiles.
