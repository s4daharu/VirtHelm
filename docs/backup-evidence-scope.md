# Scope and limits in backup evidence

**Guest → Recovery → Backup evidence** names the selected storage and,
while the archive listing is current, the app's UTC observation time.
A complete read with no matching archives differs from an incomplete
response that could not confirm a match. If some archives are visible
in an incomplete result, more may have been omitted. Unusable rows,
a truncated response, and a response exceeding the scan limit are
identified without changing the existing evidence classification.

**Open Backups** navigates within Recovery. It keeps the current storage
selection and does not load or refresh archives. The operator can
explicitly request a read in Backups. The previous observation is still
withdrawn during refresh or when the archive read scope expires, and it
does not reappear after read access recovers without a new read.

This is a UI-only change. It adds no PVE/PBS requests, persistence,
integrity verification, restore submission, or production authorization.
Recent task evidence and operator restore reports keep their separate
provenance and existing scope. See
[backup validation confidence](91-implementation-backup-validation-confidence.md).
