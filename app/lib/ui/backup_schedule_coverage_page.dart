import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/backup_schedule.dart';
import '../core/models.dart';
import 'backup_ledger_row.dart';
import 'backup_report_archive_links.dart';
import 'components.dart';
import 'guest_backup_overview_page.dart';

class BackupScheduleCoveragePage extends StatefulWidget {
  const BackupScheduleCoveragePage({
    super.key,
    required this.controller,
    required this.session,
    required this.job,
  });

  final AppController controller;
  final BackupScheduleSession session;
  final BackupSchedule job;

  @override
  State<BackupScheduleCoveragePage> createState() =>
      _BackupScheduleCoveragePageState();
}

class _BackupScheduleCoveragePageState
    extends State<BackupScheduleCoveragePage> {
  BackupScheduleCoverage? _coverage;
  BackupReportArchiveLinks? _archiveLinks;
  String? _error;
  bool _closed = false;
  bool _loading = false;

  bool get _current =>
      !_closed && widget.controller.backupScheduleSession == widget.session;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkSession);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkSession);
    super.dispose();
  }

  void _checkSession() {
    if (_closed || !mounted) return;
    if (_current) {
      if (_archiveLinks?.isCurrent == false) {
        setState(() => _archiveLinks = null);
      }
      return;
    }
    setState(() {
      _closed = true;
      _loading = false;
      _coverage = null;
      _archiveLinks = null;
      _error = null;
    });
  }

  Future<void> _load() async {
    if (!_current || _loading) return;
    final links = BackupReportArchiveLinks.capture(
      widget.controller,
      widget.session,
    );
    setState(() {
      _coverage = null;
      _archiveLinks = links;
      _error = null;
      _loading = true;
    });
    BackupScheduleCoverage? result;
    String? error;
    try {
      result = await widget.controller.inspectBackupScheduleCoverage(
        widget.session,
        widget.job,
      );
    } on PveFailure catch (failure) {
      error = switch (failure.status) {
        403 => 'This token cannot read inclusion for this job.',
        404 => 'Proxmox did not return this job. Reload the schedules list.',
        _ => 'Could not read included guests from Proxmox.',
      };
    } catch (_) {
      error = 'Could not read included guests from Proxmox.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _coverage = result;
      _archiveLinks =
          result != null &&
              !result.truncated &&
              result.skipped == 0 &&
              identical(_archiveLinks, links) &&
              links?.isCurrent == true
          ? links
          : null;
      _error =
          error ?? (result == null ? 'No current result is available.' : null);
      _loading = false;
    });
  }

  void _openBackupComparison(
    BackupReportArchiveLinks links,
    GuestBackupScanScope scope,
  ) {
    if (!mounted ||
        !_current ||
        !identical(_archiveLinks, links) ||
        !links.isCurrent ||
        !widget.controller.isGuestBackupScanCurrent(scope)) {
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GuestBackupOverviewPage(
          controller: widget.controller,
          scope: scope,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final coverage = current ? _coverage : null;
    final compactTitle = MediaQuery.textScalerOf(context).scale(20) >= 30;
    return Scaffold(
      appBar: AppBar(
        title: Text(compactTitle ? 'Inclusion' : 'Backup inclusion'),
        actions: [
          IconButton(
            tooltip: 'Reload backup inclusion',
            onPressed: current && !_loading ? () => unawaited(_load()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            key: const Key('backup-coverage-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      BackupBriefLead(
                        icon: Icons.dns_outlined,
                        eyebrow: 'INCLUSION / READ ONLY',
                        title: 'Included guests',
                        description: current
                            ? widget.job.id
                            : 'Read-only inclusion report.',
                      ),
                      const SizedBox(height: 8),
                      if (!current)
                        const MessageCard(
                          text:
                              'This connection is no longer available here. Reopen the job from backup schedules.',
                        )
                      else ...[
                        const Text(
                          'Proxmox reports only guests this token can audit. Inclusion is not proof of a backup.',
                        ),
                        const SizedBox(height: 12),
                        if (_loading)
                          const LinearProgressIndicator(
                            semanticsLabel: 'Reading backup inclusion',
                          )
                        else if (_error != null)
                          MessageCard(text: _error!)
                        else if (coverage != null) ...[
                          if (coverage.scanLimited)
                            const MessageCard(
                              text:
                                  'Guest inclusion list is too large to verify. No guests are shown.',
                            )
                          else if (coverage.truncated)
                            const MessageCard(
                              text:
                                  'Only guests from the first ${BackupScheduleCoverage.maxGuests} returned entries can be shown.',
                            ),
                          if (coverage.skipped > 0)
                            MessageCard(
                              text:
                                  '${coverage.skipped} duplicate or unreadable guest entries were omitted.',
                            ),
                          if (!coverage.scanLimited && coverage.guests.isEmpty)
                            const MessageCard(
                              text:
                                  'Proxmox returned no readable guest entries for this job.',
                            ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if (coverage != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: coverage.guests.length,
                    itemBuilder: (context, index) {
                      final guest = coverage.guests[index];
                      final links = _archiveLinks;
                      final scope = links?.scopeFor(guest.kind, guest.vmid);
                      return _CoverageGuestRow(
                        guest: guest,
                        onCheckArchives: scope == null
                            ? null
                            : () => _openBackupComparison(links!, scope),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CoverageGuestRow extends StatelessWidget {
  const _CoverageGuestRow({required this.guest, this.onCheckArchives});

  final BackupCoverageGuest guest;
  final VoidCallback? onCheckArchives;

  @override
  Widget build(BuildContext context) {
    final volumes = guest.volumes;
    final kind = switch (guest.kind) {
      'qemu' => 'VM',
      'lxc' => 'Container',
      _ => 'Guest',
    };
    return BackupLedgerRow(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$kind ${guest.vmid}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            if (guest.volumeScanLimited)
              const Text(
                'Volume list is too large to verify. Counts are hidden.',
              )
            else if (volumes == null)
              const Text('Volume details not reported')
            else ...[
              Text(
                'Volumes: ${volumes.included} included, ${volumes.excluded} excluded',
              ),
              if (volumes.unreadable > 0)
                Text(
                  '${volumes.unreadable} duplicate or unreadable volume entries',
                ),
              if (volumes.truncated)
                const Text(
                  'Volume counts cover at most the first ${BackupCoverageGuest.maxVolumes} returned entries.',
                ),
            ],
            if (onCheckArchives != null) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: onCheckArchives,
                child: const Text('Check visible backups'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
