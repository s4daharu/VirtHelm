import 'package:flutter/material.dart';

import '../core/models.dart';
import 'components.dart';

Future<T?> showHistoryPeerPicker<T extends Object>({
  required BuildContext context,
  required String title,
  required String searchLabel,
  required String emptyLabel,
  required String keyPrefix,
  required Listenable changes,
  required List<T> peers,
  required Set<T> Function() currentPeers,
  required String Function(T) name,
  required String? Function(T) identity,
  required String Function(T) choiceKey,
  required bool Function(T) isSelected,
}) async {
  var expired = false;
  var query = '';
  final selected = await showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => ListenableBuilder(
      listenable: changes,
      builder: (context, _) {
        final current = currentPeers();
        final available = peers.where(current.contains).toList(growable: false);
        expired = expired || available.isEmpty;
        if (expired) {
          return SafeArea(
            child: ListTile(
              title: const Text('Peer selection expired'),
              subtitle: const Text(
                'Inventory or the connection changed. Reopen to choose again.',
              ),
              trailing: IconButton(
                tooltip: 'Close peer picker',
                onPressed: () => Navigator.pop(sheetContext),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          );
        }
        return StatefulBuilder(
          builder: (context, updateSheet) {
            final visible = available
                .where(
                  (peer) => '${name(peer)} ${identity(peer) ?? ''}'
                      .toLowerCase()
                      .contains(query),
                )
                .toList(growable: false);
            final keyboard = MediaQuery.viewInsetsOf(context).bottom;
            return Padding(
              padding: EdgeInsets.only(bottom: keyboard),
              child: FractionallySizedBox(
                heightFactor: keyboard > 0 ? 1 : .83,
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SectionHeading(title: title),
                            const SizedBox(height: 8),
                            TextField(
                              key: ValueKey('$keyPrefix-comparison-search'),
                              autocorrect: false,
                              enableSuggestions: false,
                              enableIMEPersonalizedLearning: false,
                              onChanged: (value) => updateSheet(
                                () => query = value.trim().toLowerCase(),
                              ),
                              decoration: InputDecoration(
                                labelText: searchLabel,
                                prefixIcon: const Icon(Icons.search_rounded),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          key: ValueKey('$keyPrefix-comparison-peer-list'),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          itemCount: visible.isEmpty ? 1 : visible.length,
                          itemBuilder: (context, index) {
                            if (visible.isEmpty) {
                              return ListTile(title: Text(emptyLabel));
                            }
                            final peer = visible[index];
                            final detail = identity(peer);
                            final selected = isSelected(peer);
                            return ListTile(
                              key: ValueKey(
                                '$keyPrefix-comparison-choice-${choiceKey(peer)}',
                              ),
                              title: Text(name(peer)),
                              subtitle: detail == null ? null : Text(detail),
                              selected: selected,
                              trailing: selected
                                  ? const Icon(Icons.check_rounded)
                                  : null,
                              onTap: () => Navigator.pop(sheetContext, peer),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ),
  );
  if (selected == null || expired || !currentPeers().contains(selected)) {
    return null;
  }
  return selected;
}

class HistoryComparisonReading extends StatelessWidget {
  const HistoryComparisonReading({
    super.key,
    required this.name,
    required this.role,
    this.identity,
    required this.cpu,
    required this.memory,
  });

  final String name;
  final String role;
  final String? identity;
  final double cpu;
  final double memory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$role: $name', style: theme.textTheme.titleSmall),
          if (identity case final label?)
            Text(label, style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          Text('CPU ${formatPercent(cpu)} • memory ${formatPercent(memory)}'),
        ],
      ),
    );
  }
}

String matchedHistoryTime(DateTime timestamp) =>
    timestamp.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ');
