import 'package:flutter/material.dart';

import '../core/pbs_browser.dart';
import 'components.dart';

class PbsSyncFollowupPanel extends StatelessWidget {
  const PbsSyncFollowupPanel({
    super.key,
    required this.marked,
    required this.pair,
    required this.attempted,
    required this.outcomeLabel,
  });
  final PbsSyncObservation? marked;
  final PbsSyncComparison? pair;
  final bool attempted;
  final String Function(PbsJobOutcome) outcomeLabel;

  String _receipt(PbsSyncObservation value) {
    final received = value.receivedAt
        .toIso8601String()
        .replaceFirst('T', ' ')
        .replaceFirst('Z', ' UTC');
    final ended = value.endedAt
        .toIso8601String()
        .split('.')
        .first
        .replaceFirst('T', ' ');
    return 'Received on this device: $received\nPBS reported completion: $ended UTC\nReported outcome: ${outcomeLabel(value.outcome)}';
  }

  @override
  Widget build(BuildContext context) {
    final result = pair;
    if (result != null) {
      final job = result.first;
      return Column(
        key: const Key('pbs-sync-follow-result'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeading(
            title: result.laterCompletion
                ? 'Later reported completion time'
                : 'Same reported completion time',
          ),
          Text(
            'Job: ${job.id} · ${job.direction.name}\nConfigured local namespace: ${job.namespace.isEmpty ? 'Root namespace' : job.namespace}',
          ),
          const SizedBox(height: 8),
          Text('Marked read\n${_receipt(job)}'),
          const SizedBox(height: 8),
          Text('Reload\n${_receipt(result.second)}'),
          const SizedBox(height: 8),
          const Text(
            'Matching fields do not establish that this is the same job instance, that a run took place between reads, or that backups were copied. This is not a health or lag check.',
          ),
        ],
      );
    }
    if (attempted) {
      return const Text(
        'Cannot compare these reads. No matching pair of complete, consistent reports is available.',
      );
    }
    if (marked case final first?) {
      return Text(
        'Marked for the next Reload: ${first.id}. No request has been made by marking it.',
      );
    }
    return const SizedBox.shrink();
  }
}
