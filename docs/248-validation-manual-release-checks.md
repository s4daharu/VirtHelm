# Check native logic and the guest benchmark before manual signing

VirtHelm 0.1.205 closes a gap in the main-only manual Android prerelease
workflow. Manual runs now use the same native scheduled-check fixtures
as [Android CI](247-validation-native-scheduled-ci.md), after ensuring
the generated Gradle wrapper distribution is available. They also
resolve the guest benchmark with its existing lockfile and verify
formatting, analysis, and its smoke test.

Both steps are manual-only and must succeed before any signing material
is loaded. Automatic releases still rely on the exact successful
Android CI run and do not repeat these checks. No release is dispatched
by this change. The signer, permissions, artifact naming, version code,
publication triggers, and stable promotion policy are unchanged.

Offline regressions execute the workflow's real shell command with
a stub wrapper and test runner, proving failures stop the step. They
also verify ordering and manual-only scope. Native fixtures and the
guest smoke test are exercised locally; manual hosted signing,
physical Android, and live Proxmox are not exercised.
