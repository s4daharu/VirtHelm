# Power recovery fence: Linux SQLite precursor

This standalone test carries over the reserve-first rule from the [synthetic
power journal](344-validation-guest-power-recovery-journal.md). It is **not**
an Android storage integration. Only the Linux JVM fixture uses JNA and the
host SQLite library. There is no app dependency, profile integration, channel,
permission, real power submission, settlement, clear, or replay surface.

## Tested contract

- A valid request contains two opaque, fixed-length digests. The hold digest
  identifies one existing profile and VMID; the target digest independently
  binds the exact configuration and guest. Another configuration cannot evade
  an unresolved hold for the same VMID in that profile. The fixture uses
  synthetic, domain-separated HMAC inputs. It accepts no raw identifiers or
  credentials for storage.
- The version, revision and complete ordered roster are authenticated as one
  bounded image (at most 32 holds and 16 KiB). Checking each row alone would not
  detect removal of a hold. The reserve-only format requires revision to match
  the number of holds; it cannot prune old entries or grant a command permit.
- Reopening does not initialize missing storage. An absent, invalid or
  unreadable image/evidence returns unavailable, never clear. A capacity limit
  refuses new holds instead of evicting existing ones. Only the disposable
  harness explicitly creates a fresh fixture with an initial test image.
- The host backend checks effective SQLite WAL and FULL synchronous settings.
  It compares the expected exact prior image and writes its successor inside one
  native SQLite write transaction. It only reports a reservation after commit
  and read-back. Lost acknowledgement or competing ownership does not cause a
  retry. The child-process fixture forcibly ends its own disposable test JVM
  after SQL update before commit, or after commit before acknowledgement. A
  separate open sees no new hold in the first case and a hold in the second.
  The child receives no file path. It accepts one fresh parent permit and opens
  only a fixed test database inside the launcher's private scratch directory,
  with no pre-existing SQLite sidecars. This guards accidental external file
  access, not a malicious caller running as the same OS user.

From the repo root on Linux, use:
`bash scripts/test_power_fence_fixture.sh <installed-gradle-distribution>`.
This reuses the distribution's Kotlin compiler and bundled JNA with the
system SQLite library; no download, phone, emulator, PVE, or PBS is required.

## Boundary before Android or a real operation

Use a dedicated Android app-private no-backup directory and include the database
and sidecars in that boundary. Android's default corrupt-database handler can
delete files; use a non-destructive handler and an explicit unavailable state.
Verify the actual journal/sync settings on supported Android API levels/OEMs:
SQLite documents WAL+FULL (or rollback journal+EXTRA for power-loss durability),
not manufacturer defaults. An Android version that cannot establish those
settings must not fall back. A dedicated Android Keystore HMAC key must not
export key material or fall back to a software/app or fixture key.

The current profile configuration scope is an in-memory identity, not a
restart-stable configuration binding. Key/DB absence after prior initialization,
profile deletion, deletion/recreation and other credentials for the same
cluster need an independently reviewed policy. Whole authenticated-image
replacement with an older genuine snapshot and coordinated local reset are
**not detected** by a same-database revision, SQLite, or a Keystore HMAC key.
A Linux child-process interruption does not prove Android process-death,
OS power-loss, data transfer, or hardware-storage behavior. No writer or
release path can be enabled based on this fixture.

Primary references: [Android Auto Backup](https://developer.android.com/identity/data/autobackup),
[Android SQLite open parameters](https://developer.android.com/reference/android/database/sqlite/SQLiteDatabase.OpenParams.Builder),
[AOSP corruption handling](https://android.googlesource.com/platform/frameworks/base/+/6dd38cc5343106251c8d66ab11bb93550082e594/core/java/android/database/DefaultDatabaseErrorHandler.java),
[SQLite synchronous settings](https://www.sqlite.org/pragma.html#pragma_synchronous),
[Android Keystore](https://developer.android.com/privacy-and-security/keystore).
