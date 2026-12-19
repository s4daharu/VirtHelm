import 'package:flutter/material.dart';

import '../core/node_service_changes.dart';
import '../core/node_services.dart';
import 'node_brief.dart';

String _time(DateTime t) =>
    '${t.toUtc().toIso8601String().replaceFirst('T', ' ').replaceFirst('Z', '')} UTC';

class NodeServiceChangesView extends StatelessWidget {
  const NodeServiceChangesView({
    super.key,
    required this.node,
    required this.changes,
    required this.back,
  });
  final String node;
  final ServiceChanges changes;
  final VoidCallback back;
  Widget _field(String label, String? from, String? to, {bool failed = false}) {
    if (from == null || to == null) {
      return Text(
        '$label not comparable. Earlier: ${from ?? 'Not reported'}; later: ${to ?? 'Not reported'}.',
      );
    }
    if (from == to) return Text('$label: $to (unchanged)');
    return Text(
      '$label: $from → $to',
      style: TextStyle(fontWeight: failed ? FontWeight.bold : FontWeight.w600),
    );
  }

  @override
  Widget build(BuildContext context) {
    return NodeBriefScaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: back),
        title: const Text(
          'Service changes',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: ListView.builder(
          key: const PageStorageKey('service-change-list'),
          padding: const EdgeInsets.all(16),
          itemCount: changes.rows.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NodeBriefLeafMasthead(name: node),
                  Text('Earlier read: ${_time(changes.beforeAt)}'),
                  Text('Later read: ${_time(changes.afterAt)}'),
                  const Text(
                    'Reported at each read, not a history of what happened between them.',
                  ),
                  const SizedBox(height: 8),
                  if (changes.rows.isEmpty)
                    const Text(
                      'No confirmed differences in comparable fields or unit lists.',
                    ),
                  if (changes.incompleteUnits > 0)
                    Text(
                      'Matched units with incomplete field evidence: ${changes.incompleteUnits}.',
                    ),
                ],
              );
            }
            final r = changes.rows[i - 1];
            final a = r.before, b = r.after;
            return NodeBriefRow(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.id, style: Theme.of(context).textTheme.titleMedium),
                  if (a == null)
                    const Text('Not reported in the earlier list.'),
                  if (b == null) const Text('Not reported in the later list.'),
                  if (a == null || b == null) ...[
                    Text('Reported activity: ${(a ?? b)!.activity.label}'),
                    Text('Execution: ${(a ?? b)!.execution ?? 'Not reported'}'),
                    Text(
                      'Boot setting: ${(a ?? b)!.unitState ?? 'Not reported'}',
                    ),
                  ] else ...[
                    _field(
                      'Activity',
                      a.activity == NodeServiceActivity.unknown
                          ? null
                          : a.activity.label,
                      b.activity == NodeServiceActivity.unknown
                          ? null
                          : b.activity.label,
                      failed:
                          b.activity == NodeServiceActivity.failed &&
                          r.activityChanged,
                    ),
                    _field('Execution', a.execution, b.execution),
                    _field('Boot setting', a.unitState, b.unitState),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
