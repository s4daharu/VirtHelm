# Local restore test reports

After loading a complete archive list in **Guest → Recovery → Backups**,
choose **Record restore test** on a dated archive. Enter the UTC date of
a test performed elsewhere and its result. The four choices distinguish
a failed restore, a restore without application checks, failed application
checks and passed application checks. A report can be corrected or removed
on that archive. Missing, zero or future creation times do not qualify.
The test date must be a real day between archive creation and today (UTC).

**Backup evidence** shows the latest user-reported test day for the visible
archives, distinct from the newest backup's PVE storage and UTC timestamp.
The report identifies the specific archive. If multiple archives share the
latest test day, the card directs the reader to the individual results
instead of picking a winner. A changed or incomplete listing cannot stand
in for the reviewed archive, and an expired editor cannot save a report.

This is the manual declaration in [the recovery plan](26-backup-disaster-recovery-pbs.md)
(BKP-010), not server evidence. The [confidence assessment](91-implementation-backup-validation-confidence.md)
still stops at **Partial evidence**. Reports neither run nor authorize
restores and do not verify contents, change preflight or send requests.

## Local storage and verification

The device keeps one date and result per matching archive, up to the last
64 edited reports per profile. A SHA-256 lookup key covers the profile,
endpoint and TLS mode, node, guest type and VMID, storage, full volume ID,
creation timestamp and reported size. It matches metadata, not file contents.
It avoids keeping raw archive paths in preferences; it is not encryption.
There are no comments, credentials or task logs in these records. Profile
deletion cleans them up. An endpoint, TLS policy or credential replacement
first hides the existing reports, then discards them after the change commits.
If an endpoint or TLS metadata edit fails without changing the token, reports
return after the old profile is restored. After a failed token edit, a confirmed
rollback can show the old reports read-only for the current app session. Android
secure storage does not confirm when the restored token reaches disk, so those
reports stay hidden after restart. If rollback is uncertain, the old reports
stay hidden immediately. Restart VirtHelm before editing or recording a report
after a failed token edit. A new report then replaces the hidden data.
No package versions changed: the already locked crypto library is now
a direct dependency.

Synthetic tests exercise scope and storage isolation, failed writes,
profile-edit rollback, calendar bounds, ties, redaction, and recording and
clearing a report at 320 dp and 200% text. Live PVE, PBS, real restores and
physical Android accessibility remain separate checks.
