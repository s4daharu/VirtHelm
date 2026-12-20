import 'package:flutter/material.dart';

import '../core/task_insights.dart';
import '../core/task_log_find.dart';

/// Only constructed by the active, revocable Task Details log review route.
class TaskClueReviewBody extends StatefulWidget {
  const TaskClueReviewBody({
    super.key,
    required this.page,
    required this.families,
    required this.mayRead,
  });
  final TaskLogFindPage page;
  final Map<TaskLogClue, List<int>> families;
  final bool Function() mayRead;
  @override
  State<TaskClueReviewBody> createState() => _TaskClueReviewBodyState();
}

class _TaskClueReviewBodyState extends State<TaskClueReviewBody> {
  TaskLogClue? _family;
  int _position = 0;

  static const _labels = {
    TaskLogClue.storageSpace: 'Storage space',
    TaskLogClue.permission: 'Access or permissions',
    TaskLogClue.connection: 'Connection failure',
    TaskLogClue.lock: 'Lock contention',
  };

  void _choose(TaskLogClue family) {
    if (!mounted || !widget.mayRead() || !widget.families.containsKey(family)) {
      return;
    }
    setState(() {
      _family = family;
      _position = 0;
    });
  }

  void _move(TaskLogClue? family, int position, int delta) {
    if (!mounted ||
        !widget.mayRead() ||
        family != _family ||
        _position != position) {
      return;
    }
    final rows = widget.families[family];
    final next = position + delta;
    if (rows == null || next < 0 || next >= rows.length) return;
    setState(() => _position = next);
  }

  @override
  Widget build(BuildContext context) {
    final family = _family;
    final position = _position;
    final matches = widget.families[family];
    final index = matches?[position];
    final rows = widget.page.rows;
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Recognized clues on this page',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          const Text(
            'Choose a clue to see the original log lines. They may contain sensitive information. One line can match more than one clue; none establishes the cause.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in _labels.entries)
                if (widget.families[entry.key] case final list?)
                  ChoiceChip(
                    label: Text(
                      '${entry.value} · ${list.length} ${list.length == 1 ? 'line' : 'lines'}',
                    ),
                    selected: family == entry.key,
                    onSelected: (_) => _choose(entry.key),
                  ),
            ],
          ),
          if (index != null && matches != null) ...[
            const Divider(height: 32),
            Semantics(
              liveRegion: true,
              child: Text('Clue line ${position + 1} of ${matches.length}'),
            ),
            Wrap(
              children: [
                IconButton(
                  tooltip: 'Previous clue line',
                  onPressed: position > 0
                      ? () => _move(family, position, -1)
                      : null,
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  tooltip: 'Next clue line',
                  onPressed: position + 1 < matches.length
                      ? () => _move(family, position, 1)
                      : null,
                  icon: const Icon(Icons.arrow_downward),
                ),
              ],
            ),
            const Text('Matching line and adjacent lines from the same page'),
            for (var i = index - 1; i <= index + 1; i++)
              if (i >= 0 && i < rows.length)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Reported line ${rows[i].number}${i == index ? ' · clue' : ''}',
                        style: i == index
                            ? theme.textTheme.titleMedium
                            : theme.textTheme.labelMedium,
                      ),
                      Text(rows[i].text),
                    ],
                  ),
                ),
          ],
          if (widget.page.atVisitLimit)
            const Text(
              'This is the last page allowed in this visit, not necessarily the end of the log.',
            ),
        ],
      ),
    );
  }
}
