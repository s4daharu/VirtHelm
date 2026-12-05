import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/snapshot_ancestry.dart';
import 'components.dart';

class SnapshotAncestryPage extends StatelessWidget {
  const SnapshotAncestryPage({
    super.key,
    required this.controller,
    required this.scope,
    required this.ancestry,
    required this.isStillLoaded,
  });

  final AppController controller;
  final SnapshotAncestryScope scope;
  final SnapshotAncestry ancestry;
  final bool Function() isStillLoaded;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final current =
          controller.snapshotAncestryScope == scope && isStillLoaded();
      final compactTitle = MediaQuery.textScalerOf(context).scale(20) >= 30;
      return Scaffold(
        appBar: AppBar(
          title: Text(compactTitle ? 'Ancestry' : 'Snapshot ancestry'),
        ),
        body: SafeArea(
          child: CustomScrollView(
            key: const Key('snapshot-ancestry-list'),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeading(
                        title: 'Snapshot branches',
                        trailing: 'READ ONLY',
                      ),
                      const SizedBox(height: 8),
                      if (!current)
                        const MessageCard(
                          text:
                              'This snapshot observation is no longer current. Return to Snapshots and load it again.',
                        )
                      else ...[
                        const Text(
                          'Based on the loaded Proxmox parent links. This view cannot roll back or delete snapshots.',
                        ),
                        if (ancestry.truncated || ancestry.omitted > 0)
                          const MessageCard(
                            text:
                                'Some snapshot entries were omitted or unreadable. Unresolved ancestry is shown separately.',
                          ),
                        const SizedBox(height: 8),
                        _CurrentSnapshotCard(ancestry: ancestry),
                        if (ancestry.rows.isEmpty)
                          const MessageCard(
                            text:
                                'No readable snapshot branches were reported.',
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (current && ancestry.rows.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: ancestry.rows.length,
                    itemBuilder: (context, index) {
                      final row = ancestry.rows[index];
                      return _SnapshotBranchCard(
                        row: row,
                        startsUnresolved:
                            row.depth == null &&
                            (index == 0 ||
                                ancestry.rows[index - 1].depth != null),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

String _issueLabel(SnapshotLineageIssue issue) => switch (issue) {
  SnapshotLineageIssue.unreadableParent =>
    'An ancestry link could not be read.',
  SnapshotLineageIssue.missingParent =>
    'A parent is missing from the loaded list.',
  SnapshotLineageIssue.ambiguousParent =>
    'A snapshot identity in this ancestry is ambiguous.',
  SnapshotLineageIssue.currentAsParent =>
    'The current state cannot be a snapshot parent.',
  SnapshotLineageIssue.cycle => 'This ancestry contains a cycle.',
};

class _CurrentSnapshotCard extends StatelessWidget {
  const _CurrentSnapshotCard({required this.ancestry});
  final SnapshotAncestry ancestry;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Current state', style: Theme.of(context).textTheme.titleMedium),
          if (!ancestry.currentReported)
            Text(
              ancestry.currentIssue != null
                  ? 'Proxmox returned conflicting current-state entries.'
                  : 'Proxmox did not report the current-state entry.',
            )
          else ...[
            if (ancestry.currentParent case final parent?)
              Text('Reported parent: $parent')
            else if (ancestry.currentIssue == null)
              const Text('No parent reported'),
            if (ancestry.currentIssue case final issue?)
              Text(_issueLabel(issue)),
            const Text('This is not a restore point.'),
          ],
        ],
      ),
    ),
  );
}

class _SnapshotBranchCard extends StatelessWidget {
  const _SnapshotBranchCard({
    required this.row,
    required this.startsUnresolved,
  });
  final SnapshotLineageRow row;
  final bool startsUnresolved;

  @override
  Widget build(BuildContext context) {
    final depth = row.depth;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (startsUnresolved)
          const Padding(
            padding: EdgeInsets.only(top: 12, bottom: 8),
            child: SectionHeading(title: 'Unresolved ancestry'),
          ),
        Padding(
          padding: EdgeInsetsDirectional.only(
            start: (depth ?? 0).clamp(0, 4) * 8.0,
          ),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (row.parent case final parent?)
                    Text('Parent: $parent')
                  else if (depth == 0)
                    const Text('No parent reported'),
                  if (depth != null && depth > 0) Text('Branch depth: $depth'),
                  if (row.issue case final issue?) Text(_issueLabel(issue)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
