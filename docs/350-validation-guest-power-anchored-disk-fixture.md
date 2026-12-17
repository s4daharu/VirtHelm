# Anchored temporary-file fixture for guest power recovery

The [guest power recovery journal](344-validation-guest-power-recovery-journal.md)
can now use an opt-in fixture that writes real files only in a new,
fixture-owned temporary directory. It still uses the same bounded,
keyed journal image. No caller supplies a path. This fixture is not
wired to the app, a real profile, credentials, a server, or any power
command. The original in-memory mode still has no rollback detection.

## Simulated commit and reopen

A separate fake authority retains a monotonic revision and the SHA-256
digest of the exact published bytes for one temporary directory. It is
not reconstructed from the image or kept alongside it on disk. The
journal codec still validates its own HMAC, independently of this anchor.

1. Write the next image to a sibling staging file with
   [flush enabled](https://api.dart.dev/dart-io/File/writeAsBytesSync.html)
   and verify a bounded read-back.
2. Advance the independent anchor by exactly one revision to the new
   digest. Only a genuinely new fixture can start at revision zero.
3. [Rename](https://man7.org/linux/man-pages/man2/rename.2.html) the staged
   file over the primary in the same directory. An attempt lease or
   successful clear is acknowledged only after an exact read-back of the
   newly published image.

| Simulated interruption | Evidence on reopen |
| --- | --- |
| Stage written; anchor not advanced | Last anchored primary still current. Never use the stage. |
| Anchor advanced; primary not renamed | Unavailable. Do not use the older primary, bootstrap an empty journal, or independently promote the stage. |
| Primary renamed; acknowledgement lost | New anchored primary current. A committed hold remains blocked; a confirmed clear stays cleared. |

An older authentic file, a valid different file at the same revision,
missing or oversized bytes, and an unavailable, empty or foreign anchor
all fail closed. Opening a new owner retires older file handles and
reconciliation tickets. No failed write issues a lease to submit a
command, and nothing automatically replays an operation.

The Linux Flutter fixtures exercise actual file writes, read-back and
rename, and simulate cuts at named boundaries. They do **not** kill a
process or power-cycle a device. The memory-only anchor is deliberately
retained by the harness, not an OS trust store or hardware counter. The
fixture does not fsync the containing directory, establish interprocess
locking, recover from a lost anchor, or detect coordinated rollback of
both truly independent stores. Production key management, persistence,
device testing and any live acceptance remain separate.

From `app/`, run `flutter test --no-pub test/guest_power_recovery_disk_fixture_test.dart test/guest_power_recovery_journal_test.dart`.
