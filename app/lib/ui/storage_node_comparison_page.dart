import 'dart:async';

import 'package:flutter/material.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/storage_node_comparison.dart';
import 'backup_ledger_row.dart';
import 'components.dart';

void openStorageNodeComparison(
  BuildContext context,
  AppController controller,
  StorageNodeComparisonScope scope,
) {
  final remaining = controller.storageComparisonRemaining(scope);
  if (remaining == null) return;
  Navigator.of(
    context,
  ).push<void>(_ComparisonRoute(controller, scope, remaining));
}

/// A transient cover or a foreground/inventory change never rebinds this route.
final class _ComparisonRoute extends MaterialPageRoute<void> {
  _ComparisonRoute(this.stateController, this.scope, Duration remaining)
    : super(builder: (_) => const _ComparisonPage()) {
    _deadline = Timer(remaining, _retire);
    stateController.addListener(_check);
  }
  final AppController stateController;
  final StorageNodeComparisonScope scope;
  late final Timer _deadline;
  final changes = ValueNotifier(false);
  bool retired = false;

  void _check() {
    if (stateController.storageComparisonRemaining(scope) == null) _retire();
  }

  void _retire() {
    if (retired) return;
    retired = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isActive) changes.value = true;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _retire();
    super.didChangeNext(nextRoute);
  }

  @override
  bool didPop(void result) {
    final popped = super.didPop(result);
    if (popped) _retire();
    return popped;
  }

  @override
  void dispose() {
    stateController.removeListener(_check);
    _deadline.cancel();
    changes.dispose();
    super.dispose();
  }
}

class _ComparisonPage extends StatelessWidget {
  const _ComparisonPage();
  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context) as _ComparisonRoute;
    return AnimatedBuilder(
      animation: Listenable.merge([route.changes, route.stateController]),
      builder: (context, _) {
        final current =
            !route.retired &&
            route.isCurrent &&
            route.stateController.storageComparisonRemaining(route.scope) !=
                null;
        return Scaffold(
          appBar: AppBar(title: const Text('Node reports')),
          body: SafeArea(
            child: current
                ? _Rows(route.scope)
                : const Center(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('Comparison expired'),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows(this.scope);
  final StorageNodeComparisonScope scope;
  StorageNodeComparison get report => scope.report;
  @override
  Widget build(BuildContext context) => ListView.builder(
    padding: const EdgeInsets.all(16),
    itemCount: report.rows.length + 1,
    itemBuilder: (context, index) {
      if (index == 0) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              WorkspaceIntro(
                icon: Icons.compare_arrows_rounded,
                eyebrow: 'STORAGE / NODE REPORTS',
                title: 'Storage ID: ${report.id}',
                description:
                    'Opened from ${report.anchorNode}. Comparing reports for this exact ID on visible nodes.',
              ),
              const SizedBox(height: 8),
              const Text(
                'Matching IDs do not prove shared backing or migration compatibility. Capacities are separate per-node observations.',
              ),
              if (report.partial)
                const Text(
                  'The loaded overview is partial. A missing row cannot be attributed to a particular permission or read failure.',
                ),
              if (scope.storageCoverage case final notice?) Text(notice),
              if (scope.inventoryLimited)
                const Text(
                  'The inventory read also reported incomplete records.',
                ),
              if (report.unresolvedNodes > 0)
                Text(
                  'Unresolved node records excluded: ${report.unresolvedNodes}.',
                ),
            ],
          ),
        );
      }
      return _NodeRow(report.rows[index - 1]);
    },
  );
}

class _NodeRow extends StatelessWidget {
  const _NodeRow(this.row);
  final NodeStorageReport row;
  String _flag(bool? value) => switch (value) {
    true => 'yes',
    false => 'no',
    null => 'not reported',
  };
  String _bytes(int? bytes) => bytes == null ? 'unknown' : formatBytes(bytes);
  @override
  Widget build(BuildContext context) => BackupLedgerRow(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
      child: Column(
        key: ValueKey('node-report-${row.node}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              row.node,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (row.state == NodeReportState.reported) ...[
            Text('Backend type: ${row.type ?? 'other or not reported'}'),
            Text(
              'Enabled: ${_flag(row.enabled)} · Active: ${_flag(row.active)}',
            ),
            Text('Shared flag: ${_flag(row.shared)}'),
            Text(
              'Reported content: ${row.content.isEmpty ? 'none identified' : row.content.join(', ')}',
            ),
            if (row.unclassifiedContent)
              const Text('Some content types are not shown.'),
            Text('Used: ${_bytes(row.used)} · Total: ${_bytes(row.total)}'),
            Text('Available: ${_bytes(row.available)}'),
          ] else
            Text(switch (row.state) {
              NodeReportState.notReported =>
                'No matching row in the visible read. This does not prove the storage is absent.',
              NodeReportState.unknown =>
                'No matching row; this node’s report is unknown.',
              NodeReportState.disputed =>
                'Conflicting storage identity; details withheld.',
              NodeReportState.reported => '',
            }),
        ],
      ),
    ),
  );
}
