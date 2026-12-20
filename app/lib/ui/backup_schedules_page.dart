import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/backup_maintenance_agenda.dart';
import '../core/backup_schedule.dart';
import '../core/models.dart';
import 'app_lock_screen.dart';
import 'backup_destination_page.dart';
import 'backup_job_gaps_page.dart';
import 'backup_job_guest_lists_panel.dart';
import 'backup_ledger_row.dart';
import 'backup_maintenance_panel.dart';
import 'backup_policy_panel.dart';
import 'backup_schedule_coverage_page.dart';
import 'backup_task_followup_page.dart';
import 'components.dart';
import 'task_details_page.dart';

/// Records even a push and pop between rendered frames, so controls from the
/// previous exposure cannot reopen a comparison or select an obsolete result.
class BackupSchedulesRoute extends MaterialPageRoute<void> {
  BackupSchedulesRoute({required super.builder});

  int _coverEpoch = 0;
  final _covers = ValueNotifier(0);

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

class BackupSchedulesPage extends StatefulWidget {
  const BackupSchedulesPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final BackupScheduleSession session;

  @override
  State<BackupSchedulesPage> createState() => _BackupSchedulesPageState();
}

// A clock correction, frozen wall clock or rebuild cannot extend this read.
final class _AgendaRead {
  _AgendaRead(this.route) : cover = route._coverEpoch;
  final BackupSchedulesRoute route;
  final int cover;
  final _elapsed = Stopwatch()..start();
  DateTime _latest = DateTime.timestamp();
  bool expired = false;
  Duration? remaining(DateTime fetchedAt) {
    final now = DateTime.timestamp();
    final age = now.difference(fetchedAt);
    if (expired ||
        now.isBefore(_latest) ||
        age.isNegative ||
        !route.isCurrent ||
        route._coverEpoch != cover) {
      expired = true;
      return null;
    }
    _latest = now;
    final spent = age > _elapsed.elapsed ? age : _elapsed.elapsed;
    final left = BackupMaintenanceAgenda.maxAge - spent;
    if (left <= Duration.zero) {
      expired = true;
      return null;
    }
    return left;
  }
}

class _BackupSchedulesPageState extends State<BackupSchedulesPage>
    with WidgetsBindingObserver {
  BackupScheduleInventory? _inventory;
  String? _error;
  bool _loading = false;
  int _loadEpoch = 0;
  bool _invalidated = false;
  bool _started = false;
  _AgendaRead? _agenda;
  Timer? _agendaTimer;
  AppLockController? _lock;
  bool get _accessible {
    final state = WidgetsBinding.instance.lifecycleState;
    return _lock?.accessible != false &&
        (state == null || state == AppLifecycleState.resumed);
  }

  void _clearAgenda() {
    _agenda?.expired = true;
    _agenda = null;
    _agendaTimer?.cancel();
    _agendaTimer = null;
  }

  void _securityChanged() {
    if (!_accessible && _agenda != null && mounted) setState(_clearAgenda);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _agenda != null && mounted) {
      setState(_clearAgenda);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lock = AppLockScope.maybeOf(context);
    if (!identical(_lock, lock)) {
      _clearAgenda();
      _lock?.removeListener(_securityChanged);
      _lock = lock;
      _lock?.addListener(_securityChanged);
    }
    if (!_started) {
      _started = true;
      unawaited(_load());
    }
  }

  late bool _followupAvailable;

  bool get _current =>
      !_invalidated &&
      widget.controller.backupScheduleSession == widget.session;

  @override
  void initState() {
    super.initState();
    _followupAvailable = widget.controller.canOpenBackupTaskFollowup(
      widget.session,
    );
    widget.controller.addListener(_checkSession);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant BackupSchedulesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedOwner = !identical(oldWidget.controller, widget.controller);
    if (changedOwner) {
      oldWidget.controller.removeListener(_checkSession);
      widget.controller.addListener(_checkSession);
    }
    if (changedOwner || oldWidget.session != widget.session) _retire();
  }

  void _retire() {
    _clearAgenda();
    _invalidated = true;
    _inventory = null;
    _error = null;
    _loading = false;
  }

  @override
  void dispose() {
    _clearAgenda();
    _lock?.removeListener(_securityChanged);
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_checkSession);
    super.dispose();
  }

  void _checkSession() {
    if (_invalidated || !mounted) return;
    if (_current) {
      final available = widget.controller.canOpenBackupTaskFollowup(
        widget.session,
      );
      if (available != _followupAvailable) {
        setState(() => _followupAvailable = available);
      }
      return;
    }
    setState(_retire);
  }

  Future<void> _load() async {
    if (!_current || _loading) return;
    final route = ModalRoute.of(context);
    _clearAgenda();
    final agenda =
        route is BackupSchedulesRoute && route.isCurrent && _accessible
        ? _AgendaRead(route)
        : null;
    _agenda = agenda;
    setState(() {
      _loadEpoch++;
      _loading = true;
      _inventory = null;
      _error = null;
    });
    BackupScheduleInventory? result;
    String? error;
    try {
      result = await widget.controller.inspectBackupSchedules(widget.session);
      if (result == null) error = 'Schedules are no longer available.';
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'This token cannot read cluster backup schedules. Proxmox requires Sys.Audit on /.'
          : 'Could not read backup schedules from Proxmox.';
    } catch (_) {
      error = 'Could not read backup schedules from Proxmox.';
    }
    if (!mounted || !_current) return;
    if (agenda != null && identical(_agenda, agenda) && result != null) {
      final left = agenda.remaining(result.fetchedAt);
      if (left != null && _accessible) {
        _agendaTimer = Timer(left, () {
          if (mounted && identical(_agenda, agenda)) setState(_clearAgenda);
        });
      } else {
        _clearAgenda();
      }
    }
    setState(() {
      _inventory = result;
      _error = error;
      _loading = false;
    });
  }

  void _openBackupTaskFollowup() {
    if (!_current || ModalRoute.of(context)?.isCurrent != true) return;
    final controller = widget.controller;
    final scope = controller.backupTaskFollowupScope(widget.session);
    if (scope == null) return;
    unawaited(
      Navigator.of(context).push<void>(
        BackupTaskFollowupRoute(
          builder: (reportContext) => BackupTaskFollowupPage(
            report: scope.report,
            changes: controller,
            investigation: (controller: controller, scope: scope),
            isScopeCurrent: () => controller.isBackupTaskFollowupCurrent(scope),
            canInspect: (worker) =>
                controller.currentBackupFollowupTask(scope, worker) != null,
            onInspect: (worker) {
              final task = controller.currentBackupFollowupTask(scope, worker);
              if (task == null ||
                  !reportContext.mounted ||
                  ModalRoute.of(reportContext)?.isCurrent != true) {
                return;
              }
              unawaited(
                Navigator.of(reportContext).push<void>(
                  MaterialPageRoute<void>(
                    builder: (detailsContext) {
                      final detailsRoute = ModalRoute.of<void>(detailsContext);
                      if (detailsRoute == null ||
                          controller.currentBackupFollowupTask(scope, worker) !=
                              task) {
                        return const Scaffold(
                          body: SafeArea(
                            child: MessageCard(
                              text:
                                  'This task observation expired. Reopen the follow-up report.',
                            ),
                          ),
                        );
                      }
                      return TaskDetailsPage(
                        controller: controller,
                        entrySession: scope.session,
                        node: task.node,
                        upid: task.upid,
                        title: 'Backup worker task',
                        backupFollowup: (
                          scope: scope,
                          worker: worker,
                          route: detailsRoute,
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final followupAvailable =
        current && widget.controller.canOpenBackupTaskFollowup(widget.session);
    final inventory = current ? _inventory : null;
    final owner = ModalRoute.of(context);
    final loadEpoch = _loadEpoch;
    final compactTitle = MediaQuery.textScalerOf(context).scale(20) >= 30;
    return Scaffold(
      appBar: AppBar(
        title: Text(compactTitle ? 'Schedules' : 'Backup schedules'),
        actions: [
          IconButton(
            tooltip: 'Reload backup schedules',
            onPressed: current && !_loading ? () => unawaited(_load()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            key: const Key('backup-schedule-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const BackupBriefLead(
                        icon: Icons.event_note_outlined,
                        eyebrow: 'SCHEDULES / READ ONLY',
                        title: 'Cluster jobs',
                        description:
                            'Schedules don’t prove guest coverage, backup success, or a tested restore.',
                      ),
                      if (current) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          key: const Key('open-backup-job-gaps'),
                          onPressed: () {
                            if (!_current) return;
                            unawaited(
                              Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => BackupJobGapsPage(
                                    controller: widget.controller,
                                    session: widget.session,
                                  ),
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.rule_outlined),
                          label: const Text('Guests outside jobs'),
                        ),
                        OutlinedButton.icon(
                          key: const Key('open-backup-task-followup'),
                          onPressed: followupAvailable
                              ? _openBackupTaskFollowup
                              : null,
                          icon: const Icon(Icons.receipt_long_outlined),
                          label: const Text('Backup task follow-up'),
                        ),
                        if (!followupAvailable)
                          const Text(
                            'No current task window. Refresh the connection on Home to check again.',
                          ),
                      ],
                      const SizedBox(height: 12),
                      if (!current)
                        const MessageCard(
                          text:
                              'This connection is no longer available here. Check it on Home, then reopen backup schedules.',
                        )
                      else if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading backup schedules',
                        )
                      else if (_error != null)
                        MessageCard(text: _error!)
                      else if (inventory != null) ...[
                        Text(
                          'Read ${_timestamp(context, inventory.fetchedAt)}',
                        ),
                        if (owner is BackupSchedulesRoute)
                          ValueListenableBuilder<int>(
                            valueListenable: owner._covers,
                            builder: (context, _, _) {
                              final epoch = owner._coverEpoch;
                              bool isCurrent() =>
                                  mounted &&
                                  _current &&
                                  !_loading &&
                                  _loadEpoch == loadEpoch &&
                                  identical(_inventory, inventory) &&
                                  owner.isCurrent &&
                                  owner._coverEpoch == epoch;
                              final agenda = _agenda;
                              bool agendaCurrent() =>
                                  isCurrent() &&
                                  _accessible &&
                                  agenda != null &&
                                  identical(agenda, _agenda) &&
                                  agenda.remaining(inventory.fetchedAt) != null;
                              return Column(
                                key: ValueKey((inventory, loadEpoch, epoch)),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  BackupPolicyPanel(
                                    inventory: inventory,
                                    isCurrent: isCurrent,
                                  ),
                                  BackupMaintenancePanel(
                                    key: ObjectKey(agenda),
                                    inventory: inventory,
                                    isCurrent: agendaCurrent,
                                  ),
                                  if (inventory.rows.length >= 2)
                                    BackupJobGuestListsPanel(
                                      inventory: inventory,
                                      isCurrent: isCurrent,
                                      read: (job) => widget.controller
                                          .inspectBackupScheduleCoverage(
                                            widget.session,
                                            job,
                                          ),
                                    ),
                                ],
                              );
                            },
                          ),
                        if (inventory.scanLimited)
                          const MessageCard(
                            text:
                                'Backup job list is too large to verify. No jobs are shown.',
                          )
                        else if (inventory.truncated)
                          const MessageCard(
                            text:
                                'Only jobs from the first ${BackupScheduleInventory.maxRows} returned entries can be shown.',
                          ),
                        if (inventory.skipped > 0)
                          MessageCard(
                            text:
                                '${inventory.skipped} duplicate or unreadable job entries were omitted.',
                          ),
                        if (inventory.rows.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          SectionHeading(
                            title: 'Reported jobs',
                            trailing: '${inventory.rows.length} SHOWN',
                          ),
                        ],
                        if (!inventory.scanLimited && inventory.rows.isEmpty)
                          MessageCard(
                            text: inventory.truncated || inventory.skipped > 0
                                ? 'No readable jobs in this response.'
                                : 'Proxmox returned no configured jobs.',
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (inventory != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: inventory.rows.length,
                    itemBuilder: (context, index) {
                      final job = inventory.rows[index];
                      return _ScheduleRow(
                        job: job,
                        onDestination: () {
                          if (!_current || !identical(_inventory, inventory)) {
                            return;
                          }
                          unawaited(
                            Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => BackupDestinationPage(
                                  controller: widget.controller,
                                  session: widget.session,
                                  job: job,
                                ),
                              ),
                            ),
                          );
                        },
                        onInspect: () {
                          if (!_current || !identical(_inventory, inventory)) {
                            return;
                          }
                          unawaited(
                            Navigator.of(context).push<void>(
                              BackupScheduleCoverageRoute(
                                builder: (_) => BackupScheduleCoveragePage(
                                  controller: widget.controller,
                                  session: widget.session,
                                  job: job,
                                ),
                              ),
                            ),
                          );
                        },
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

String _timestamp(BuildContext context, DateTime timestamp) {
  final local = timestamp.toLocal();
  final locale = MaterialLocalizations.of(context);
  return '${locale.formatMediumDate(local)}, '
      '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))} (local)';
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.job,
    required this.onInspect,
    required this.onDestination,
  });

  final BackupSchedule job;
  final VoidCallback onInspect;
  final VoidCallback onDestination;

  String get _targets => switch (job.targets) {
    BackupScheduleTargets.all => 'All guests in scope',
    BackupScheduleTargets.allExcept => 'All guests with exclusions',
    BackupScheduleTargets.selected => 'Selected guests',
    BackupScheduleTargets.pool => 'Pool-based selection',
    BackupScheduleTargets.unknown => 'Not reported or unreadable',
  };

  String get _retention {
    final status = job.retentionKind;
    if (status == BackupRetentionKind.notReported) {
      return 'No job override reported';
    }
    if (status == BackupRetentionKind.unreadable) {
      return 'Not readable for this job';
    }
    if (job.retention['keep-all'] == 1) return 'Keep all backups';
    const labels = {
      'keep-last': 'last',
      'keep-hourly': 'hourly',
      'keep-daily': 'daily',
      'keep-weekly': 'weekly',
      'keep-monthly': 'monthly',
      'keep-yearly': 'yearly',
    };
    return [
      for (final entry in labels.entries)
        if ((job.retention[entry.key] ?? 0) > 0)
          '${job.retention[entry.key]} ${entry.value}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final enabled = job.enabled;
    return BackupLedgerRow(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                job.id,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            Text(switch (enabled) {
              true => 'Enabled',
              false => 'Disabled',
              null => 'Enabled state not reported',
            }),
            const SizedBox(height: 8),
            Text('Schedule: ${job.schedule ?? 'Not reported'}'),
            if (job.nextRun case final next?)
              Text('Server estimate: ${_timestamp(context, next)}'),
            Text('Node restriction: ${job.node ?? 'Not reported'}'),
            Text('Storage: ${job.storage ?? 'Not reported'}'),
            Text('Targets: $_targets'),
            Text('Retention override: $_retention'),
            const SizedBox(height: 8),
            Tooltip(
              message: 'Check destination for ${job.id}',
              child: OutlinedButton(
                key: ValueKey('inspect-backup-destination-${job.id}'),
                onPressed: onDestination,
                child: const Text('Check destination'),
              ),
            ),
            const SizedBox(height: 8),
            Tooltip(
              message: 'View included guests for ${job.id}',
              child: OutlinedButton(
                key: ValueKey('inspect-backup-inclusion-${job.id}'),
                onPressed: onInspect,
                child: const Text('View included guests'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
