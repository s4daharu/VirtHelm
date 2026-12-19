# Explain a foreground threshold decision and compare two backup jobs

- **Incidents → Manage threshold rules → Explain this foreground rule** shows
  the last accepted foreground decision for the exact saved rule, its UTC
  observation time, and the sample, count or elapsed interval where known.
  Missing data is not an all-clear. Opening the explanation neither samples
  again nor fires an alert. The evidence expires two minutes after inventory
  adoption without relying on wall-clock progress; covering or replacing the
  rule screen also retires the open report. See
  [foreground rule evidence](foreground-rule-evidence.md).
- **Home → Backup schedules → Compare guest lists** compares two separately
  requested inclusion reports from different jobs in one accepted schedule
  list. It shows guest types and IDs reported by both, only A or only B.
  These are not simultaneous observations or proof of protection; incomplete
  or ambiguous data is not used to infer absence. See
  [two-job guest-list comparison](backup-two-job-guest-lists.md).

These workflows do not change alert delivery, edit backup schedules, or
perform server operations beyond the selected existing read-only requests.
They do not change the roadmap's server, physical-device, or restore
acceptance gates.
