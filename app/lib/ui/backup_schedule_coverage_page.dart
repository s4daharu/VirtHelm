import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/backup_inclusion_comparison.dart';
import '../core/backup_schedule.dart';
import '../core/models.dart';
import 'backup_ledger_row.dart';
import 'backup_report_archive_links.dart';
import 'components.dart';
import 'guest_backup_overview_page.dart';

/// A cover invalidates comparison controls synchronously, even if the covering
/// route is popped before the next frame. The notification retires the view.
class BackupScheduleCoverageRoute extends MaterialPageRoute<void> {
  BackupScheduleCoverageRoute({required super.builder});

  final _covers = ValueNotifier(0);
  int _coverEpoch = 0;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) {
      _coverEpoch++;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isActive) _covers.value = _coverEpoch;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    _covers.dispose();
    super.dispose();
  }
}

typedef _InclusionRead = ({
  BackupScheduleCoverage coverage,
  DateTime acceptedAt,
});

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
  _InclusionRead? _read;
  _InclusionRead? _marked;
  BackupInclusionComparison? _comparison;
  DateTime? _comparisonBefore;
  bool _showComparison = false;
  bool _comparisonUnavailable = false;
  BackupScheduleCoverageRoute? _route;
  int _loadEpoch = 0;

  void _clearComparison() {
    _marked = null;
    _comparison = null;
    _comparisonBefore = null;
    _showComparison = false;
    _comparisonUnavailable = false;
  }

  void _onCovered() {
    if (mounted) setState(_clearComparison);
  }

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (identical(route, _route)) return;
    _route?._covers.removeListener(_onCovered);
    _route = route is BackupScheduleCoverageRoute ? route : null;
    _route?._covers.addListener(_onCovered);
    _clearComparison();
  }

  @override
  void didUpdateWidget(covariant BackupScheduleCoveragePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedController = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (changedController) {
      oldWidget.controller.removeListener(_checkSession);
      widget.controller.addListener(_checkSession);
    }
    if (changedController ||
        oldWidget.session != widget.session ||
        !identical(oldWidget.job, widget.job)) {
      _loadEpoch++;
      _clearComparison();
      _read = null;
      _archiveLinks = null;
      _error = null;
      _closed = false;
      _loading = false;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _route?._covers.removeListener(_onCovered);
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
      _read = null;
      _clearComparison();
      _archiveLinks = null;
      _error = null;
    });
  }

  Future<void> _load() async {
    if (!_current || _loading) return;
    final request = ++_loadEpoch;
    final route = _route;
    final coverEpoch = route?._coverEpoch;
    final marked = route?.isCurrent == true ? _marked : null;
    final links = BackupReportArchiveLinks.capture(
      widget.controller,
      widget.session,
    );
    setState(() {
      _read = null;
      _clearComparison();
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
    if (!mounted || !_current || request != _loadEpoch) return;
    setState(() {
      _read = result == null
          ? null
          : (coverage: result, acceptedAt: DateTime.now().toUtc());
      if (marked != null &&
          result != null &&
          route?.isCurrent == true &&
          route?._coverEpoch == coverEpoch) {
        _comparison = BackupInclusionComparison.between(
          marked.coverage,
          result,
        );
        _comparisonBefore = marked.acceptedAt;
        _comparisonUnavailable = _comparison == null;
      }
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
    final read = current ? _read : null;
    final coverage = read?.coverage;
    final route = _route;
    final coverEpoch = route?._coverEpoch;
    final request = _loadEpoch;
    bool currentExposure() =>
        mounted &&
        _current &&
        identical(route, _route) &&
        route?.isCurrent == true &&
        route?._coverEpoch == coverEpoch &&
        request == _loadEpoch;
    final comparison = _comparison;
    if (read != null &&
        comparison != null &&
        _showComparison &&
        currentExposure()) {
      void close() {
        if (currentExposure() && identical(_comparison, comparison)) {
          setState(() => _showComparison = false);
        }
      }

      return _InclusionComparisonView(
        comparison: comparison,
        jobId: widget.job.id,
        before: _comparisonBefore!,
        after: read.acceptedAt,
        onBack: close,
      );
    }
    Future<void> reload() async {
      if (route == null || currentExposure()) await _load();
    }

    final compactTitle = MediaQuery.textScalerOf(context).scale(20) >= 30;
    return Scaffold(
      appBar: AppBar(
        title: Text(compactTitle ? 'Inclusion' : 'Backup inclusion'),
        actions: [
          IconButton(
            tooltip: 'Reload backup inclusion',
            onPressed: current && !_loading ? () => unawaited(reload()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: reload,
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
                          if (route != null) ...[
                            if (_comparisonUnavailable)
                              const MessageCard(
                                text:
                                    'The new guest list was incomplete. '
                                    'No comparison is available.',
                              ),
                            if (comparison != null)
                              OutlinedButton(
                                onPressed: () {
                                  if (currentExposure() &&
                                      identical(_comparison, comparison) &&
                                      identical(_read, read)) {
                                    setState(() => _showComparison = true);
                                  }
                                },
                                child: const Text('Compare inclusion reads'),
                              ),
                            if (_marked != null)
                              const Text(
                                'Reload to compare this read with the next.',
                              )
                            else if (comparison == null &&
                                BackupInclusionComparison.canMark(coverage))
                              OutlinedButton(
                                onPressed: () {
                                  if (currentExposure() &&
                                      identical(_read, read) &&
                                      _marked == null) {
                                    setState(() => _marked = read);
                                  }
                                },
                                child: const Text('Mark this read'),
                              ),
                          ],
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

class _InclusionComparisonView extends StatelessWidget {
  const _InclusionComparisonView({
    required this.comparison,
    required this.jobId,
    required this.before,
    required this.after,
    required this.onBack,
  });

  final BackupInclusionComparison comparison;
  final String jobId;
  final DateTime before;
  final DateTime after;
  final VoidCallback onBack;

  String _stamp(DateTime timestamp) =>
      '${timestamp.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} UTC';
  String _counts(BackupInclusionCounts counts) =>
      '${counts.included} included, ${counts.excluded} excluded';

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) onBack();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: onBack),
        title: const Text('Compare reads'),
      ),
      body: SafeArea(
        child: ListView.builder(
          key: const Key('backup-inclusion-comparison'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: comparison.changes.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const BackupBriefLead(
                    icon: Icons.compare_arrows_outlined,
                    eyebrow: 'READ ONLY',
                    title: 'Inclusion comparison',
                    description:
                        'Compares two permission-filtered reads of the same job. '
                        'Equal counts do not identify disks. These reads do not '
                        'prove that backups ran or explain why a guest appeared '
                        'or disappeared.',
                  ),
                  const SizedBox(height: 8),
                  Text('Job: $jobId'),
                  Text('Before: ${_stamp(before)}'),
                  Text('After: ${_stamp(after)}'),
                  if (comparison.unresolvedKinds != 0)
                    Text(
                      '${comparison.unresolvedKinds} guest IDs not compared '
                      'because the guest type was unknown or differed.',
                    ),
                  if (comparison.unavailableCounts != 0)
                    Text(
                      '${comparison.unavailableCounts} matching guest rows '
                      'had incomplete or unavailable volume counts.',
                    ),
                  if (comparison.changes.isEmpty)
                    const MessageCard(
                      text: 'No differences in the comparable observations.',
                    ),
                ],
              );
            }
            final row = comparison.changes[index - 1];
            return BackupLedgerRow(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${row.kind == 'qemu' ? 'VM' : 'Container'} ${row.vmid}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    switch (row.change) {
                      BackupInclusionChange.newlyReported => const Text(
                        'Newly reported',
                      ),
                      BackupInclusionChange.notReportedAgain => const Text(
                        'Not reported again',
                      ),
                      BackupInclusionChange.counts => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Before: ${_counts(row.before!)}'),
                          Text('After: ${_counts(row.after!)}'),
                        ],
                      ),
                    },
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}
