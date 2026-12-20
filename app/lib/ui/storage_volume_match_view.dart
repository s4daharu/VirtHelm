import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/storage_volume_match.dart';
import 'backup_ledger_row.dart';

class StorageVolumeMatchView extends StatelessWidget {
  const StorageVolumeMatchView({
    super.key,
    required this.report,
    required this.storage,
    required this.close,
  });

  final StorageVolumeMatch report;
  final StoragePool storage;
  final VoidCallback close;

  static String _time(DateTime at) =>
      '${at.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: BackButton(onPressed: close),
      title: const Text(
        'Reported guest ID matches',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    body: SafeArea(
      child: ListView.builder(
        key: const Key('volume-id-match-list'),
        padding: const EdgeInsets.all(16),
        itemCount: report.rows.length + 1,
        itemBuilder: (ctx, i) {
          if (i == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${storage.id} on ${storage.node} · ${report.kind.label}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text('Volume read accepted: ${_time(report.volumeReadAt)}'),
                Text('Guest inventory observed: ${_time(report.inventoryAt)}'),
                const SizedBox(height: 8),
                const Text(
                  'This compares reported IDs only. A match does not establish ownership or attachment. No match does not mean a volume is unused.',
                ),
              ],
            );
          }
          final row = report.rows[i - 1];
          final description = switch (row.state) {
            VolumeMatchState.matched =>
              'Inventory: ${report.guestKind} ${row.id} on ${row.node}${row.template ? ' (template)' : ''}',
            VolumeMatchState.noReportedId =>
              'No usable reported guest ID for this volume.',
            VolumeMatchState.differentKind =>
              'The same ID is listed as a different guest kind.',
            VolumeMatchState.notVisible =>
              '${report.guestKind} ${row.id} not found in loaded guest inventory.',
          };
          return BackupLedgerRow(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.volume,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (row.id case final id?)
                    Text('Volume reported ${report.guestKind} ID: $id'),
                  Text(description),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
