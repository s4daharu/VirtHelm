import 'package:flutter/material.dart';

import '../core/models.dart' show formatBytes;
import '../core/pbs_browser.dart' show PbsSnapshot, PbsVerification;
import '../core/pbs_snapshot_comparison.dart';
import 'backup_ledger_row.dart';

class PbsSnapshotComparisonPanel extends StatelessWidget {
  const PbsSnapshotComparisonPanel({
    super.key,
    required this.pair,
    required this.partial,
  });

  final PbsSnapshotPair pair;
  final bool partial;

  String _when(DateTime time) =>
      '${time.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

  String _gap(Duration value) => [
    for (final (count, unit) in [
      (value.inDays, 'day'),
      (value.inHours % 24, 'hour'),
      (value.inMinutes % 60, 'minute'),
      (value.inSeconds % 60, 'second'),
    ])
      if (count > 0) '$count $unit${count == 1 ? '' : 's'}',
  ].join(', ');

  Widget _point(String heading, PbsSnapshot snapshot) => BackupLedgerRow(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(heading, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text(_when(snapshot.time)),
          Text(
            'Reported verification: ${switch (snapshot.verification) {
              PbsVerification.passed => 'Passed',
              PbsVerification.failed => 'Failed',
              PbsVerification.notReported => 'Not reported',
              PbsVerification.unrecognized => 'Could not be interpreted',
            }}',
          ),
          Text(
            'Reported protection: ${switch (snapshot.protected) {
              true => 'On',
              false => 'Off',
              null => 'Not reported',
            }}',
          ),
          Text(
            'Reported size: ${switch (snapshot.reportedSizeBytes) {
              final size? => formatBytes(size),
              null => 'Not reported',
            }}',
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Only reported fields from these two snapshots in this loaded response. '
        'This does not test a restore or establish recovery readiness.',
      ),
      if (partial)
        const Text(
          'This loaded response is partial. Other recovery points may exist.',
        ),
      const SizedBox(height: 6),
      Text('Reported timestamps are ${_gap(pair.gap)} apart.'),
      LayoutBuilder(
        builder: (context, constraints) {
          final earlier = _point('Earlier selected point', pair.earlier);
          final later = _point('Later selected point', pair.later);
          return constraints.maxWidth >= 560 &&
                  MediaQuery.textScalerOf(context).scale(16) <= 24
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: earlier),
                    Expanded(child: later),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [earlier, later],
                );
        },
      ),
    ],
  );
}
