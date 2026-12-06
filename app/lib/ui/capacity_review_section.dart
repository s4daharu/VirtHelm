import 'package:flutter/material.dart';

import '../core/capacity_review.dart';
import '../core/models.dart';
import 'components.dart';

/// Fresh inventory measurements, with storage included only when current.
class CapacityReviewSection extends StatelessWidget {
  const CapacityReviewSection({
    super.key,
    required this.inventory,
    required this.storages,
    required this.storageCurrent,
    required this.isTrusted,
    this.onOpen,
  });

  final Inventory inventory;
  final List<StoragePool> storages;
  final bool isTrusted;
  final bool storageCurrent;
  final ValueChanged<CapacitySignal>? onOpen;

  @override
  Widget build(BuildContext context) {
    final review = isTrusted
        ? CapacityReview.evaluate(
            inventory: inventory,
            storages: storageCurrent ? storages : const [],
          )
        : null;
    final theme = Theme.of(context);
    return Column(
      key: const Key('capacity-review'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading(
          title: 'Capacity review',
          trailing: 'SNAPSHOT ONLY',
        ),
        const SizedBox(height: 8),
        if (review == null)
          const MessageCard(
            title: 'Current capacity unavailable',
            text:
                'Capacity review is unavailable until a fresh, complete '
                'foreground inventory read succeeds.',
          )
        else ...[
          if (!storageCurrent)
            const MessageCard(
              key: Key('capacity-storage-unavailable'),
              title: 'Storage not assessed',
              text: 'No complete current storage reading.',
            ),
          if (review.usableMeasurements == 0)
            const MessageCard(
              title: 'No usable capacity measurements',
              text: 'Missing metrics must not be treated as healthy.',
            )
          else if (review.signals.isEmpty)
            const MessageCard(
              title: 'No elevated readings in the sample',
              text: 'Unread or unscanned resources are still unknown.',
            )
          else ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Showing ${review.signals.length} elevated '
                '${review.signals.length == 1 ? 'reading' : 'readings'}.',
                key: const Key('capacity-signals-shown'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
            for (var index = 0; index < review.signals.length; index++) ...[
              _CapacitySignalCard(
                key: Key('capacity-signal-$index'),
                signal: review.signals[index],
                onTap: onOpen == null
                    ? null
                    : () => onOpen!(review.signals[index]),
              ),
              const SizedBox(height: 6),
            ],
          ],
          ExpansionTile(
            key: const Key('capacity-review-coverage'),
            tilePadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline_rounded),
            title: const Text('Coverage and limits'),
            subtitle: Text(
              '${review.usableMeasurements} measured • '
              '${review.missingMeasurements} missing or ambiguous'
              '${review.truncated ? ' • scan capped' : ''}',
            ),
            children: const [
              Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'Shows up to five readings at 85% usage or above, '
                  'highest first. This is not a health assessment. '
                  'No trend, forecast, storage aggregation, or automatic action.',
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _CapacitySignalCard extends StatelessWidget {
  const _CapacitySignalCard({
    super.key,
    required this.signal,
    required this.onTap,
  });

  final CapacitySignal signal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(signal.metric.label, style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  signal.resource,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (onTap != null)
                const ExcludeSemantics(
                  child: Icon(Icons.chevron_right_rounded),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text('${signal.percentage} used in this snapshot'),
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: signal.fraction,
              minHeight: 5,
              borderRadius: BorderRadius.circular(8),
              color: theme.colorScheme.tertiary,
            ),
          ),
        ],
      ),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : InkWell(
              key: ValueKey('open-capacity-${signal.resource}'),
              onTap: onTap,
              child: content,
            ),
    );
  }
}
