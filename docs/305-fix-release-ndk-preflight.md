# Verify the Android NDK before opening release signing

VirtHelm 0.1.267 passed app and documentation CI, but its
[release build](https://github.com/s4daharu/VirtHelm/actions/runs/47942499276)
failed when Gradle received an unreadable archive for NDK 28.2.13676358.
No tag or signed artifact was published for that run.

The hosted release job now resolves the NDK revision from the
installed pinned Flutter SDK and verifies the generated Gradle runner
uses that setting. It checks the existing package's revision and
compiler, or uses the Android SDK's own
[sdkmanager](https://developer.android.com/tools/sdkmanager) to install
the exact revision. Installation attempts and wait times are bounded.
Success requires both a successful installer exit and a usable local
package; a repeated failure stops before reading signing credentials.

No signing policy, publication or live acceptance requirements change.
Offline fixtures exercise the decision and retry paths. Only a
successful hosted release and separate artifact verification establish
that a new signed APK was published.
