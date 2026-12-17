# Offline Android power-fence instrumentation candidate

This test-only APK exercises the [reserve-only fence](power-fence-sqlite-fixture.md)
through Android's local SQLite and Keystore APIs. It is not VirtHelm, a signed
release, a power-operation implementation, or evidence that an Android device
has run the tests.

## Isolation and expected checks

- The manifest and Android sources live in `scripts/tests/android_power_fence/`.
  The self-targeting instrumentation APK has its own application ID
  `com.s4daharu.virthelm.fencefixture`. It includes no shell, Flutter channel,
  main app classes, ordinary Android app components, or permissions. It asserts
  the fixture package before opening any local state. Backup and cleartext are
  disabled. The build uses a disposable fixture signing key, not an app key.
- The fixture installs on API 26 and higher by manifest, but its runner reports
  `UNSUPPORTED_API_26_27` with a distinct non-pass result on API 26–27 before
  creating a case, key or database. The explicit SQLite journal/sync settings
  in `OpenParams.Builder` require API 28. The Android class does not fall back
  to legacy SQLite defaults, and it verifies effective `wal` / `FULL` on the
  handle. All fixture code uses an Android-compatible shared hex codec instead
  of Java's API-34 `HexFormat`.
- An explicit fresh test case creates a new random directory in the credential-
  protected app's `Context.noBackupFilesDir` and a dedicated non-exportable
  Android Keystore HMAC key. Opening an existing case uses only its existing
  file and alias; it never creates missing state or rotates a key to recover
  access. Database files and their sidecars stay inside the same test-only
  directory. Corruption uses a non-deleting handler and becomes unavailable.
- An exact expected image is compared and updated inside one SQLite write
  transaction. An acknowledgement requires a successful commit and read-back.
  The shared contract authenticates the entire roster and revision, not
  individual rows in isolation. Opaque fixture digests only; no PIN, password,
  real endpoint, task identifier, account token, command, settlement, or replay.
- The compiled instrumentation cases check reserve/reopen, a changed
  configuration not evading a hold, an unverifiable snapshot image, and
  key/DB loss in separate disposable cases. Only an actual runtime result
  `fence-result=PASSED` could verify those Android cases; compilation alone
  does not. These cases do not cover Android process death, power cuts, OEM
  filesystem behavior, app-data transfer or device backup.

## Compile-only validation

With preinstalled Android API 36 and Build Tools 36.0.0, Java 17+,
and the Gradle distribution's Kotlin compiler:

```sh
bash scripts/build_android_power_fence_fixture.sh <installed-sdk> <installed-gradle-distribution> <new-output.apk>
```

The script compiles, dexes, aligns and signs the fixture; it verifies the
signature, API range, package, runner, no permissions, and absence of host JNA
and Flutter code in the DEX. It never checks for an ADB device or installs the
APK. No fixture step is attached to the normal VirtHelm Android/release workflow.
Use a dedicated emulator or explicitly approved test device for future
instrumentation; do not treat the API-26–27 unsupported result as a run pass.
A later emulator run would install only this test APK with `adb install -t`
and execute `am instrument -w -r
com.s4daharu.virthelm.fencefixture/.FenceInstrumentation` on that emulator.

Keystore HMAC plus a SQLite revision cannot detect replacement with an older
authentic database or coordinated loss of all local state. A restart-stable
production configuration identifier, explicit prior-initialization/recovery
policy, process-death and portability review, physical/OEM validation and
independent security review remain gates. Do not enable any app or server
operation on the evidence of this fixture.

Primary references: [Android SQLite open parameters](https://developer.android.com/reference/android/database/sqlite/SQLiteDatabase.OpenParams.Builder),
[Android auto backup](https://developer.android.com/identity/data/autobackup),
[Android Keystore](https://developer.android.com/privacy-and-security/keystore),
[Android instrumentation manifest](https://developer.android.com/guide/topics/manifest/instrumentation-element),
[SQLite synchronous modes](https://www.sqlite.org/pragma.html#pragma_synchronous).
