import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/guest_backup_overview.dart';
import 'components.dart';
import 'guest_detail_section.dart';

class GuestBackupOverviewPage extends StatefulWidget {
  const GuestBackupOverviewPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final GuestBackupScanScope scope;

  @override
  State<GuestBackupOverviewPage> createState() =>
      _GuestBackupOverviewPageState();
}

class _GuestBackupOverviewPageState extends State<GuestBackupOverviewPage> {
  GuestBackupOverview? _overview;
  bool _loading = false;
  bool _started = false;
  bool _invalidated = false;
  ModalRoute<dynamic>? _route;

  bool get _current =>
      mounted &&
      _route?.isCurrent == true &&
      !_invalidated &&
      widget.controller.isGuestBackupScanCurrent(widget.scope);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (!_started && _route?.isCurrent == true) {
      _started = true;
      unawaited(_scan());
    } else {
      _checkScope();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _checkScope() {
    if (!_started || _invalidated || _current || !mounted) return;
    setState(() {
      _invalidated = true;
      _overview = null;
      _loading = false;
    });
  }

  Future<void> _scan() async {
    if (_loading || !_current) return;
    setState(() {
      _loading = true;
      _overview = null;
    });
    final result = await widget.controller.inspectGuestBackupOverview(
      widget.scope,
      isOpen: () => _current,
    );
    if (!mounted || !_current) return;
    setState(() {
      _loading = false;
      _overview = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final overview = current ? _overview : null;
    final guest = widget.scope.guest;
    final compactTitle = MediaQuery.textScalerOf(context).scale(20) >= 30;
    return Scaffold(
      appBar: AppBar(
        title: Text(compactTitle ? 'Backups' : 'Backup comparison'),
        actions: [
          IconButton(
            tooltip: 'Check backup storage again',
            onPressed: current && !_loading ? () => unawaited(_scan()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          key: const Key('guest-backup-storage-overview'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            const SectionHeading(
              title: 'Backup storage',
              trailing: 'READ ONLY',
            ),
            const SizedBox(height: 8),
            if (!current)
              const MessageCard(
                text:
                    'This comparison is no longer current. Go back and reopen the comparison.',
              )
            else ...[
              Text(
                '${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid} on ${guest.node}',
              ),
              const SizedBox(height: 8),
              const Text(
                'This checks archives visible to your token on this node. Visibility does not verify an archive or test a restore.',
              ),
              const SizedBox(height: 12),
              if (_loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Checking backup storage',
                )
              else if (overview == null)
                const MessageCard(
                  text: 'No current storage comparison is available.',
                )
              else ...[
                _BackupSummary(overview: overview),
                const SizedBox(height: 12),
                for (final check in overview.checks)
                  _BackupStorageRow(check: check),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

String _localBackupTime(BuildContext context, DateTime timestamp) {
  final local = timestamp.toLocal();
  final locale = MaterialLocalizations.of(context);
  return '${locale.formatMediumDate(local)}, '
      '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))} (local)';
}

class _BackupSummary extends StatelessWidget {
  const _BackupSummary({required this.overview});

  final GuestBackupOverview overview;

  @override
  Widget build(BuildContext context) {
    final newest = overview.newestVisible;
    final theme = Theme.of(context);
    return GuestDetailSection(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              newest.isNotEmpty
                  ? 'Newest visible archive'
                  : overview.hasMatchingArchive
                  ? 'No comparable archive timestamp'
                  : overview.hasReadableResponse
                  ? overview.partial
                        ? 'No matching archive confirmed'
                        : 'No matching archive visible'
                  : 'No storage could be checked',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            if (newest.isNotEmpty) ...[
              Text(_localBackupTime(context, newest.first.latestAt!)),
              Text(newest.map((check) => check.storage).join(', ')),
            ],
            Text(
              'Attempted ${overview.checks.length} of ${overview.eligibleCount} eligible storage locations.',
            ),
            if (overview.partial) ...[
              const SizedBox(height: 6),
              Text(
                newest.isEmpty
                    ? 'Partial view. Matching archives may exist outside this check.'
                    : 'Partial view. A newer archive may exist elsewhere.',
                style: theme.textTheme.labelLarge,
              ),
            ],
            if (overview.discoveryLimited)
              const Text(
                'Some storage could not be evaluated from the inventory.',
              ),
            if (overview.uncheckedCount > 0)
              Text(
                '${overview.uncheckedCount} locations were outside this check’s ${GuestBackupOverview.maxStorages}-storage limit.',
              ),
          ],
        ),
      ),
    );
  }
}

class _BackupStorageRow extends StatelessWidget {
  const _BackupStorageRow({required this.check});

  final BackupStorageCheck check;

  @override
  Widget build(BuildContext context) {
    final timestamp = check.latestAt;
    final description = switch (check.status) {
      BackupStorageCheckStatus.denied => 'Permission denied',
      BackupStorageCheckStatus.unavailable => 'Could not check this storage',
      BackupStorageCheckStatus.partial =>
        'Response incomplete or timestamps unreadable',
      BackupStorageCheckStatus.checked =>
        timestamp != null ? 'Checked' : 'No matching archives returned',
    };
    return GuestDetailSection(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(check.storage, style: Theme.of(context).textTheme.titleSmall),
            Text(description),
            if (timestamp != null) Text(_localBackupTime(context, timestamp)),
          ],
        ),
      ),
    );
  }
}
