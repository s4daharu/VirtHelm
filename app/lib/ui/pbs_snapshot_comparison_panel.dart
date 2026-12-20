import 'package:flutter/material.dart';

import '../core/models.dart' show formatBytes;
import '../core/pbs_browser.dart' show PbsSnapshot, PbsVerification;
import '../core/pbs_snapshot_comparison.dart';
import 'backup_ledger_row.dart';
import 'pbs_snapshot_contents_panel.dart' show pbsContentCategoryLabel;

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

  Widget _entryCategories(BuildContext context) {
    final entries = pair.entries;
    String describe(PbsEntryListState state) => switch (state) {
      PbsEntryListState.reported => 'PBS reported a usable entry list.',
      PbsEntryListState.empty => 'PBS reported an empty entry list.',
      PbsEntryListState.notReported => 'PBS did not report an entry list.',
      PbsEntryListState.unrecognized =>
        'The entry list could not be interpreted.',
      PbsEntryListState.tooMany =>
        'The entry list exceeds the 128-entry limit.',
      PbsEntryListState.omitted =>
        'The entry list contains unusable or repeated names.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Reported entry categories',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        if (entries == null)
          const Text(
            'Counts withheld: the loaded snapshot response is partial or inconsistent.',
          )
        else ...[
          if (entries.byKind == null ||
              entries.earlier == PbsEntryListState.empty)
            Text('Earlier point: ${describe(entries.earlier)}'),
          if (entries.byKind == null ||
              entries.later == PbsEntryListState.empty)
            Text('Later point: ${describe(entries.later)}'),
          if (entries.byKind case final counts?) ...[
            for (final MapEntry(key: kind, value: count) in counts.entries)
              if (count.earlier > 0 || count.later > 0)
                Text(
                  '${pbsContentCategoryLabel(kind)}: earlier ${count.earlier}, later ${count.later}',
                ),
            const Text(
              'Only categories present in either list are shown. These counts do not identify changed files or show what can be restored.',
            ),
          ] else
            const Text('Counts withheld for both points.'),
        ],
      ],
    );
  }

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
      const SizedBox(height: 8),
      _entryCategories(context),
    ],
  );
}
