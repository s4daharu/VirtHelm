# Compare more of what PBS reports

- **Read usage history** charts reported filesystem-usage ranges by UTC
  date on a shared scale. Blank dates are missing observations, not zero,
  and the chart does not forecast capacity. See
  [filesystem usage history](400-implementation-pbs-filesystem-usage-history.md).
- **Snapshots** shows reported entry-category counts for two selected
  recovery points when both lists are usable. Counts do not identify
  changed files or establish recoverability. See
  [recovery point comparison](pbs-snapshot-comparison.md).
- **Read prune jobs → Compare two prune policies** compares the reported
  settings of two visible jobs from one scoped read. Back dismisses an
  open picker before navigating. This does not predict retention or run
  a prune. See [configured retention rules](pbs-prune-retention-rules.md).

These views reuse the existing scoped reads and change neither permissions
nor server operations. Physical-device and live-server acceptance are not
implied.
