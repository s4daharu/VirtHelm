import 'package:flutter/material.dart';

import '../core/restore_test_coverage.dart';
import 'restore_test_dialog.dart' show archiveTimestamp, reportedRestoreTest;

class RestoreTestCoveragePanel extends StatelessWidget {
  const RestoreTestCoveragePanel({
    super.key,
    required this.coverage,
    required this.unavailable,
    required this.onReview,
  });

  final RestoreTestCoverage? coverage;
  final String unavailable;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final result = coverage;
    final newest = result?.newestAt;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Semantics(
        header: true,
        child: Text(
          'Restore-test coverage',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (result == null)
          Text(unavailable)
        else if (newest == null)
          const Text('No matching archive was listed on the selected storage.')
        else ...[
          Text(
            '${result.reportCount} of ${result.archiveCount} listed '
            'archives have matching local reports.',
          ),
          const SizedBox(height: 8),
          Text(
            'Newest creation time reported by PVE: ${archiveTimestamp(newest)}',
          ),
          if (result.newestCount > 1)
            Text(
              '${result.reportsAtNewest} of ${result.newestCount} archives '
              'at that time have matching local reports. No single archive '
              'or result was selected.',
            )
          else if (result.newestReport case final report?) ...[
            const Text('Newest listed archive: matching local report.'),
            Text(reportedRestoreTest(report)),
          ] else
            const Text('Newest listed archive: no matching local report.'),
          const SizedBox(height: 8),
          const Text(
            'A report records an external test, not a verification by '
            'VirtHelm. A missing report does not mean no test was run.',
          ),
          if (onReview != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton(
                key: const Key('guest-review-archives-without-report'),
                onPressed: onReview,
                child: const Text('Review archives without a report'),
              ),
            ),
        ],
      ],
    );
  }
}
