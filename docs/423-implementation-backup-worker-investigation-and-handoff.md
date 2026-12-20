# Investigate one reported backup worker and prepare a handoff

- **Backup schedules → Backup task follow-up → Investigate worker** opens a
  read-only case for an eligible non-OK worker using already loaded, bounded
  history. It makes no request on entry. The ordinary task viewer is unchanged.
- **Read task status and log**, when explicitly selected, allows one status
  request for the exact worker and one first-page log request only after its
  identity is confirmed. There are no automatic retries or extra pages in
  this workspace. It reports coverage, not raw logs or a diagnosis.
- **Preview handoff → Copy handoff** copies the reviewed, fixed-field summary
  only after an explicit copy. The summary excludes server and worker
  identities, raw replies, and log text. The device may retain copied text.

See [selected worker evidence](backup-investigation-case.md) for exact scope,
expiry, and evidence limits. This workflow runs no backup or restore, and
does not establish cause, archive integrity, or recoverability.
Physical-device and live-server acceptance are not implied.
