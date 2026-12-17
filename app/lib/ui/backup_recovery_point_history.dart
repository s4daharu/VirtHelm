import 'package:flutter/material.dart';

import '../core/backup_recovery_points.dart';
import 'restore_test_dialog.dart' show archiveTimestamp;

class BackupRecoveryPointHistory extends StatelessWidget {
  const BackupRecoveryPointHistory({
    super.key,
    required this.storage,
    required this.points,
  });

  final String storage;
  final BackupRecoveryPoints points;

  @override
  Widget build(BuildContext context) {
    final oldest = points.oldest;
    final newest = points.newest;
    final gap = points.longestGap;
    final count = points.pointCount;
    return Card(
      child: ExpansionTile(
        title: const Text('Recovery-point history'),
        subtitle: Text(
          count == 0
              ? 'No usable creation times'
              : '$count distinct dated point${count == 1 ? '' : 's'}',
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text('Based on archive creation times reported on $storage.'),
          const SizedBox(height: 8),
          if (oldest != null)
            Text(
              '${count == 1 ? 'Dated point' : 'Oldest dated point'}: '
              '${archiveTimestamp(oldest)}',
            ),
          if (newest != null && count > 1)
            Text('Newest dated point: ${archiveTimestamp(newest)}'),
          if (gap != null) ...[
            const SizedBox(height: 8),
            Text(
              'Longest observed gap: '
              '${_formatGap(gap.later.difference(gap.earlier))}',
            ),
            Text('From ${archiveTimestamp(gap.earlier)}'),
            Text('To ${archiveTimestamp(gap.later)}'),
          ] else
            const Text('Need two distinct dated points to calculate a gap.'),
          if (points.partial) ...[
            const SizedBox(height: 8),
            const Text('Partial view. Other recovery points may be missing.'),
            if (points.undatedVolumeCount > 0)
              Text(
                'Volumes without a usable date: ${points.undatedVolumeCount}',
              ),
            if (points.conflictingVolumeCount > 0)
              Text(
                'Volumes with conflicting dates: ${points.conflictingVolumeCount}',
              ),
            if (points.unusableRowCount > 0)
              Text('Unusable archive rows: ${points.unusableRowCount}'),
          ],
          const SizedBox(height: 8),
          const Text(
            'Intervals between visible dates are not proof of missed jobs, backup integrity, or recoverability.',
          ),
        ],
      ),
    );
  }
}

String _formatGap(Duration duration) => [
  if (duration.inDays > 0) '${duration.inDays}d',
  if (duration.inHours % 24 > 0) '${duration.inHours % 24}h',
  if (duration.inMinutes % 60 > 0) '${duration.inMinutes % 60}m',
  if (duration.inSeconds % 60 > 0) '${duration.inSeconds % 60}s',
  if (duration.inSeconds == 0) 'less than 1s',
].join(' ');
