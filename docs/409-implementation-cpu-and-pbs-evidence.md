# Node CPU readings and reported PBS encryption

## Node Metrics

After an explicit Metrics load, **Review high CPU readings** reviews the same
node and timeframe's accepted CPU averages against a fixed 85% review
threshold. Zero is a usable reading; missing, invalid and disputed values are
not. Groups represent consecutive reported samples with the expected UTC
spacing and sufficient supporting observations. A gap is not treated as
continuous load. Incomplete or ambiguous series cannot support groups.
The display does not create alerts, add requests, or change charts. Replacing
the request, context or trusted inventory retires the review.

## Backup Server

**Review reported encryption** summarizes the explicit encryption metadata
for usable archive rows in the already-loaded selected snapshot scope.
It separates encrypted, sign-only and explicitly not encrypted reports from
unknown evidence, and does not count the manifest as an archive report.
See the [wire evidence and limitations](pbs-reported-encryption.md).
This preview does not connect to the server again, inspect encryption keys,
verify archives, or claim that a backup is recoverable.

Both reviews are session-only and read-only. Synthetic tests cover narrow
large-text layouts, incomplete data, context changes and request counts.
The live operation and physical-device acceptance gates remain separate.
