import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/backup_destination.dart';
import '../core/backup_schedule.dart';
import 'backup_ledger_row.dart';
import 'components.dart';

class BackupDestinationPage extends StatelessWidget {
  const BackupDestinationPage({
    super.key,
    required this.controller,
    required this.session,
    required this.job,
  });

  final AppController controller;
  final BackupScheduleSession session;
  final BackupSchedule job;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final report = controller.inspectBackupDestination(session, job);
      return Scaffold(
        appBar: AppBar(
          title: const Text('Destination'),
          actions: [
            IconButton(
              tooltip: 'Refresh storage inventory',
              onPressed:
                  report != null &&
                      !controller.refreshing &&
                      job.storage != null
                  ? () {
                      if (controller.inspectBackupDestination(session, job) ==
                              null ||
                          controller.refreshing) {
                        return;
                      }
                      unawaited(controller.refreshManually());
                    }
                  : null,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            key: const Key('backup-destination-list'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              WorkspaceIntro(
                icon: Icons.storage_outlined,
                eyebrow: 'DESTINATION / READ ONLY',
                title: 'Backup destination',
                description: report == null
                    ? 'Read-only storage report.'
                    : job.id,
              ),
              const SizedBox(height: 8),
              if (report == null)
                const MessageCard(
                  text:
                      'Reopen this job from Backup schedules to see current details.',
                )
              else ...[
                if (job.storage case final storage?)
                  Text('Configured storage: $storage'),
                if (job.node case final node?)
                  Text('Restricted to node: $node'),
                const SizedBox(height: 8),
                const Text(
                  'These are visible storage observations, not a check of job permissions, capacity needed, or backup success.',
                ),
                const SizedBox(height: 12),
                switch (report.state) {
                  BackupDestinationState.storageNotReported => const MessageCard(
                    text:
                        'Proxmox did not report a readable storage destination. No default is assumed.',
                  ),
                  BackupDestinationState.nodeRestrictionUnreadable =>
                    const MessageCard(
                      text:
                          'The configured node restriction could not be read. Other nodes are not used as substitutes.',
                    ),
                  BackupDestinationState.observationUnavailable =>
                    controller.refreshing
                        ? const LinearProgressIndicator(
                            semanticsLabel: 'Refreshing storage inventory',
                          )
                        : const MessageCard(
                            text:
                                'No current storage observation. Refresh inventory to check again.',
                          ),
                  BackupDestinationState.observed => const Text(
                    'From the current storage inventory',
                  ),
                },
                if (report.state == BackupDestinationState.observed) ...[
                  if (report.incomplete)
                    const MessageCard(
                      text:
                          'The view is incomplete. Not every location can be evaluated.',
                    ),
                  if (report.omitted > 0)
                    Text(
                      '${report.omitted} ambiguous or out-of-limit observations were omitted.',
                    ),
                  if (report.rows.isEmpty)
                    const MessageCard(
                      text:
                          'This destination was not observed in the selected node scope. That does not mean it is unavailable.',
                    ),
                  for (final row in report.rows) _DestinationRow(row: row),
                ],
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _DestinationRow extends StatelessWidget {
  const _DestinationRow({required this.row});

  final BackupDestinationRow row;

  @override
  Widget build(BuildContext context) => BackupLedgerRow(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(row.node, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(switch (row.enabled) {
            true => 'Storage enabled',
            false => 'Storage disabled',
            null => 'Enabled state not reported',
          }),
          Text(switch (row.active) {
            true => 'Storage active',
            false => 'Storage inactive',
            null => 'Active state not reported',
          }),
          Text(switch (row.backupContent) {
            true => 'Backup content listed',
            false => 'Backup content not listed',
            null => 'Content types not reported',
          }),
        ],
      ),
    ),
  );
}
