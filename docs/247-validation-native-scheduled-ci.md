# Run scheduled-check Kotlin fixtures in Android CI

VirtHelm 0.1.204 adds a required Android CI step after the ARM64 debug
compile. It runs two synthetic JVM fixture sets against the production
Kotlin helpers: scheduled task identity/completion and threshold
samples/confirmation. A failing fixture makes Android CI fail, so that
commit does not automatically publish a signed prerelease.

The runner reuses the Android wrapper's already-installed Gradle
distribution and [its embedded Kotlin compiler](https://docs.gradle.org/current/userguide/compatibility.html#kotlin).
It uses a JVM 17 target, capped heaps and a temporary JAR; it does not
install a second compiler, make network calls, publish a test artifact
or access signing credentials. An explicit Gradle distribution path can
be passed when reproducing the check locally. Missing or ambiguous
compiler files fail the gate rather than silently skipping tests.

This checks native logic, not Android WorkManager, physical delivery
or live Proxmox. The manual release path, signing, runtime app behavior,
and stable promotion policy are unchanged.
