import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_lock.dart';
import '../core/models.dart' show formatBytes;
import '../core/pbs_browser.dart';
import '../core/pbs_endpoint_presets.dart';
import '../core/pbs_job_window.dart';
import '../core/pbs_snapshot_comparison.dart';
import '../core/pbs_snapshot_contents.dart';
import '../core/pbs_snapshot_days.dart';
import '../core/pbs_snapshot_handoff.dart';
import 'app_lock_screen.dart';
import 'backup_ledger_row.dart';
import 'pbs_snapshot_contents_panel.dart';
import 'components.dart';
import 'pbs_snapshot_comparison_panel.dart';
import 'pbs_encryption_review_panel.dart';
import 'pbs_incident_time_panel.dart';
import 'pbs_snapshot_days_panel.dart';
import 'pbs_snapshot_handoff_panel.dart';
import 'pbs_snapshot_count_panel.dart';
import 'pbs_job_window_panel.dart';
import 'pbs_prune_rules_panel.dart';
import 'pbs_sync_followup_panel.dart';
import 'pbs_usage_chart.dart';

class OpenPbsBrowserButton extends StatelessWidget {
  const OpenPbsBrowserButton({super.key, this.presetRepository});

  final PbsPresetRepository? presetRepository;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('open-pbs-browser'),
    icon: const Icon(Icons.backup_outlined),
    label: const Text('Browse Backup Server'),
    onPressed: () => Navigator.of(context).push(
      PbsBrowserRoute(
        builder: (_) => PbsBrowserPage(presetRepository: presetRepository),
      ),
    ),
  );
}

/// Like the local settings review route, retire synchronously even when a
/// popup covers and uncovers the page before a dependency rebuild.
class PbsBrowserRoute extends MaterialPageRoute<void> {
  PbsBrowserRoute({required super.builder});

  int _coverEpoch = 0;
  VoidCallback? _onRetire;

  void _retire() {
    _coverEpoch++;
    _onRetire?.call();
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
}

class PbsBrowserPage extends StatefulWidget {
  const PbsBrowserPage({
    super.key,
    this.gatewayFactory = DioPbsBrowserGateway.new,
    this.presetRepository,
  });

  final PbsGatewayFactory gatewayFactory;
  final PbsPresetRepository? presetRepository;

  @override
  State<PbsBrowserPage> createState() => _PbsBrowserPageState();
}

enum _PbsLevel {
  stores('Datastores', Icons.storage_outlined),
  namespaces('Namespaces', Icons.account_tree_outlined),
  groups('Backup groups', Icons.folder_outlined),
  snapshots('Snapshots', Icons.restore_page_outlined),
  usageHistory('Local filesystem usage history', Icons.show_chart_rounded),
  storageMetrics('Storage metrics', Icons.pie_chart_outline_rounded),
  garbageCollection('Garbage collection status', Icons.storage_outlined),
  verificationJobs('Verification jobs', Icons.fact_check_outlined),
  pruneJobs('Prune jobs', Icons.rule_folder_outlined),
  syncJobs('Sync jobs', Icons.sync_outlined);

  const _PbsLevel(this.label, this.icon);
  final String label;
  final IconData icon;

  _PbsLevel? get parent => switch (this) {
    _PbsLevel.stores => null,
    _PbsLevel.namespaces => _PbsLevel.stores,
    _PbsLevel.usageHistory ||
    _PbsLevel.storageMetrics ||
    _PbsLevel.garbageCollection ||
    _PbsLevel.verificationJobs ||
    _PbsLevel.syncJobs ||
    _PbsLevel.pruneJobs ||
    _PbsLevel.groups => _PbsLevel.namespaces,
    _PbsLevel.snapshots => _PbsLevel.groups,
  };
}

typedef _Row = ({
  String title,
  String? subtitle,
  String? searchNamespace,
  VoidCallback? open,
  PbsVerification? verification,
  PbsJobOutcome? jobOutcome,
  int? snapshotEpochMicros,
  PbsPruneRules? pruneRules,
});
typedef _BrowsePosition = ({String query, int visible});

final class _SnapshotComparisonScope {
  const _SnapshotComparisonScope({
    required this.sequence,
    required this.routeEpoch,
    required this.store,
    required this.namespace,
    required this.group,
    required this.window,
    required this.dayIndex,
    required this.counts,
  });

  final int sequence;
  final int routeEpoch;
  final String store;
  final String namespace;
  final PbsGroup group;
  final PbsSnapshotPairWindow window;
  final PbsSnapshotDayIndex? dayIndex;
  final PbsSnapshotCounts? counts;
  Map<int, PbsSnapshotContents> get contents => window.reportedContents;
}

const _pageSize = 40;

class _PbsBrowserPageState extends State<PbsBrowserPage>
    with WidgetsBindingObserver {
  final _address = TextEditingController();
  final _token = TextEditingController();
  final _secret = TextEditingController();
  final _filter = TextEditingController();
  final _presetLabel = TextEditingController();
  final _verificationMenu = MenuController();
  final _jobOutcomeMenu = MenuController();
  final _pruneFirstMenu = MenuController();
  final _pruneSecondMenu = MenuController();
  final _form = GlobalKey<FormState>();
  final _parentPositions = <_BrowsePosition>[];

  PbsBrowserGateway? _gateway;
  _PbsLevel _level = _PbsLevel.stores;
  String? _server;
  String? _version;
  String? _store;
  String? _namespace;
  PbsGroup? _group;
  String? _error;
  List<_Row> _rows = const [];
  PbsVerification? _verification;
  PbsJobOutcome? _jobOutcome;
  PbsGarbageCollectionStatus? _gc;
  PbsStorageMetrics? _metrics;
  PbsUsageHistory? _history;
  PbsJobWindowSource? _jobWindow;
  PbsPrunePairSource? _prunePair;
  String? _followStore;
  bool _followParentAccepted = false;
  PbsSyncRead? _syncRead;
  bool Function()? _syncReadLive;
  PbsSyncObservation? _syncMark;
  PbsSyncComparison? _syncPair;
  bool _syncAttempted = false;
  int _syncRevision = 0;
  _SnapshotComparisonScope? _snapshotComparison;
  final _selectedSnapshots = <int>{};
  int? _inspectedSnapshot;
  int _comparisonEpoch = 0;
  int _handoffEpoch = 0;
  bool _handoffCopying = false;
  bool _handoffAttached = true;
  InheritedElement? _handoffLockOwner;
  AppLockController? _handoffLock;
  bool _encryptionReviewOpen = false;
  PbsEncryptionFilter _encryptionFilter = PbsEncryptionFilter.all;
  int _encryptionReviewEpoch = 0;
  bool _partial = false;
  bool _busy = false;
  int _sequence = 0;
  int _visible = _pageSize;
  bool _foreground = true;
  int _formEpoch = 0;
  bool _editingPreset = false;
  bool _presetBusy = false;
  String? _presetMessage;
  PbsBrowserRoute? _ownerRoute;
  bool _routeWipePending = false;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Register for owner replacement and observe access loss synchronously;
    // the lock can revoke and grant again before this widget rebuilds.
    final lock = AppLockScope.maybeOf(context);
    final lockOwner = context
        .getElementForInheritedWidgetOfExactType<AppLockScope>();
    if (!identical(_handoffLockOwner, lockOwner) ||
        !identical(_handoffLock, lock)) {
      _handoffEpoch++;
      _handoffLock?.removeListener(_handoffAccessChanged);
      _handoffLockOwner = lockOwner;
      _handoffLock = lock;
      _handoffLock?.addListener(_handoffAccessChanged);
    }
    final route = ModalRoute.of(context);
    final owner = route is PbsBrowserRoute ? route : null;
    if (!identical(owner, _ownerRoute)) {
      _ownerRoute?._onRetire = null;
      if (_ownerRoute != null) _retireRoute();
      _ownerRoute = owner;
      owner?._onRetire = _retireRoute;
    }
  }

  bool get _routeLive =>
      mounted &&
      _foreground &&
      !_routeWipePending &&
      _ownerRoute?.isCurrent == true;

  void _retireRoute() {
    // Invalidate queued actions and requests before Navigator can uncover us.
    _sequence++;
    _formEpoch++;
    _retireSnapshotComparison();
    _jobWindow = null;
    _prunePair = null;
    _retireSyncRead();
    final gateway = _gateway;
    _gateway = null;
    gateway?.close();
    if (_routeWipePending) return;
    _routeWipePending = true;
    // Navigator may call during build; don't notify attached text fields
    // then. Body is already withheld and no request may start or commit.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_routeWipePending) return;
      _routeWipePending = false;
      _disconnect(clearAddress: true);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didUpdateWidget(PbsBrowserPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.presetRepository, widget.presetRepository) ||
        oldWidget.gatewayFactory != widget.gatewayFactory) {
      _disconnect(clearAddress: true, repaint: false);
    }
  }

  @override
  void activate() {
    super.activate();
    _handoffAttached = true;
  }

  @override
  void deactivate() {
    _handoffAttached = false;
    _handoffEpoch++;
    super.deactivate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _handoffLock?.removeListener(_handoffAccessChanged);
    _ownerRoute?._onRetire = null;
    _sequence++;
    _retireSnapshotComparison();
    _jobWindow = null;
    _prunePair = null;
    _retireSyncRead();
    _gateway?.close();
    _address.dispose();
    _token.dispose();
    _secret.dispose();
    _filter.dispose();
    _presetLabel.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nowForeground = state == AppLifecycleState.resumed;
    if (_foreground == nowForeground) return;
    _foreground = nowForeground;
    if (nowForeground && mounted) {
      setState(() {});
    } else {
      _disconnect(clearAddress: true);
    }
  }

  void _clearCredentialForm() {
    _formEpoch++;
    _token.clear();
    _secret.clear();
    _presetLabel.clear();
    _editingPreset = false;
    _presetBusy = false;
    _presetMessage = null;
  }

  void _disconnect({
    bool clearAddress = false,
    String? error,
    bool repaint = true,
  }) {
    final gateway = _gateway;
    _sequence++;
    _retireSnapshotComparison();
    _jobWindow = null;
    _prunePair = null;
    _retireSyncRead();
    _followStore = null;
    _followParentAccepted = false;
    gateway?.close();
    if (clearAddress) _address.clear();
    _clearCredentialForm();
    _filter.clear();
    _parentPositions.clear();
    _gateway = null;
    _server = null;
    _version = null;
    _store = null;
    _namespace = null;
    _group = null;
    _level = _PbsLevel.stores;
    _verification = null;
    _jobOutcome = null;
    _busy = false;
    _error = error;
    _partial = false;
    _rows = const [];
    _gc = null;
    _metrics = null;
    _history = null;
    _visible = _pageSize;
    if (mounted && repaint) setState(() {});
  }

  bool _formCurrent(int epoch) =>
      _routeLive && _formEpoch == epoch && _version == null && !_busy;

  void _retireSnapshotComparison() {
    _comparisonEpoch++;
    _handoffEpoch++;
    _snapshotComparison = null;
    _inspectedSnapshot = null;
    _selectedSnapshots.clear();
    _encryptionReviewOpen = false;
    _encryptionFilter = PbsEncryptionFilter.all;
    _encryptionReviewEpoch++;
  }

  bool _comparisonCurrent(_SnapshotComparisonScope comparison) =>
      _routeLive &&
      _gateway != null &&
      _level == _PbsLevel.snapshots &&
      !_busy &&
      _error == null &&
      identical(comparison, _snapshotComparison) &&
      _sequence == comparison.sequence &&
      _ownerRoute?._coverEpoch == comparison.routeEpoch &&
      _store == comparison.store &&
      _namespace == comparison.namespace &&
      _group == comparison.group;

  void _handoffAccessChanged() {
    if (_handoffLock?.accessible == false) _handoffEpoch++;
  }

  bool _handoffAccessCurrent() {
    if (!mounted || !_handoffAttached || _handoffLock?.accessible == false) {
      return false;
    }
    // Also check the current ancestor, not only the last dependency build.
    final owner = context
        .getElementForInheritedWidgetOfExactType<AppLockScope>();
    final lock = context
        .getInheritedWidgetOfExactType<AppLockScope>()
        ?.notifier;
    return identical(_handoffLockOwner, owner) && identical(_handoffLock, lock);
  }

  bool _handoffCurrent(
    _SnapshotComparisonScope scope,
    int time,
    int handoffEpoch,
  ) =>
      _comparisonCurrent(scope) &&
      _handoffAccessCurrent() &&
      _handoffEpoch == handoffEpoch &&
      _inspectedSnapshot == time &&
      scope.dayIndex != null &&
      scope.window.canSelect(time);

  Future<bool> _copySnapshotHandoff(
    _SnapshotComparisonScope scope,
    int time,
    int handoffEpoch,
    String text,
  ) async {
    if (_handoffCopying || !_handoffCurrent(scope, time, handoffEpoch)) {
      return false;
    }
    // A native write already sent cannot be recalled on navigation. No other
    // handoff in this browser may issue a copy while it is still pending.
    setState(() => _handoffCopying = true);
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } finally {
      if (mounted) setState(() => _handoffCopying = false);
    }
  }

  PbsSnapshotContents? _encryptionEvidence(
    _SnapshotComparisonScope scope,
    _Row row,
  ) {
    final time = row.snapshotEpochMicros;
    return time != null && scope.window.canSelect(time)
        ? scope.contents[time] ?? PbsSnapshotContents.notReported
        : null;
  }

  void _changeEncryptionReview(
    _SnapshotComparisonScope scope,
    int epoch, {
    PbsEncryptionFilter? filter,
  }) {
    if (!_comparisonCurrent(scope) ||
        _encryptionReviewEpoch != epoch ||
        (filter != null &&
            (!_encryptionReviewOpen || filter == _encryptionFilter))) {
      return;
    }
    setState(() {
      final previous = _encryptionFilter;
      _encryptionReviewEpoch++;
      _handoffEpoch++;
      if (filter == null) {
        _encryptionReviewOpen = !_encryptionReviewOpen;
        _encryptionFilter = PbsEncryptionFilter.all;
      } else {
        _encryptionFilter = filter;
      }
      if (previous != _encryptionFilter) _visible = _pageSize;
    });
  }

  void _toggleSnapshot(
    _SnapshotComparisonScope comparison,
    int epoch,
    int time,
  ) {
    if (!_comparisonCurrent(comparison) ||
        _comparisonEpoch != epoch ||
        !comparison.window.canSelect(time) ||
        (!_selectedSnapshots.contains(time) &&
            _selectedSnapshots.length >= 2)) {
      return;
    }
    setState(() {
      _comparisonEpoch++;
      if (!_selectedSnapshots.remove(time)) _selectedSnapshots.add(time);
    });
  }

  void _clearComparison(_SnapshotComparisonScope comparison, int epoch) {
    if (!_comparisonCurrent(comparison) || _comparisonEpoch != epoch) return;
    setState(() {
      _comparisonEpoch++;
      _selectedSnapshots.clear();
    });
  }

  void _addressEdited(String _) {
    if (!_formCurrent(_formEpoch)) return;
    // Even two distinct HTTPS names resolving to one machine are distinct
    // possible token recipients. No draft token survives any origin edit.
    _disconnect();
  }

  Future<void> _connect(int epoch) async {
    if (!_formCurrent(epoch) ||
        _presetBusy ||
        !(_form.currentState?.validate() ?? false)) {
      return;
    }
    final PbsConnection connection;
    try {
      connection = PbsConnection(
        address: _address.text,
        tokenId: _token.text,
        secret: _secret.text,
      );
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    FocusScope.of(context).unfocus();
    _token.clear();
    _secret.clear();
    final PbsBrowserGateway gateway;
    try {
      gateway = widget.gatewayFactory(connection);
    } catch (_) {
      if (_formCurrent(epoch)) {
        _disconnect(error: 'Could not open the PBS connection.');
      }
      return;
    }
    if (!_formCurrent(epoch)) {
      gateway.close();
      return;
    }
    _gateway?.close();
    _gateway = gateway;
    _server = connection.address;
    await _load();
  }

  void _setRows<T>(
    PbsRows<T> result,
    _Row Function(T) make,
    bool Function() isCurrent, {
    PbsWindowJob Function(T)? projectJob,
  }) {
    _rows = result.items
        .map((value) {
          final row = make(value);
          final open = row.open;
          return (
            title: row.title,
            verification: row.verification,
            jobOutcome: row.jobOutcome,
            snapshotEpochMicros: row.snapshotEpochMicros,
            pruneRules: row.pruneRules,
            subtitle: row.subtitle,
            searchNamespace: row.searchNamespace,
            // A queued tap must not reuse a row with a different parent, a
            // refreshed list, or a newly connected PBS session.
            open: open == null
                ? null
                : () {
                    if (isCurrent()) open();
                  },
          );
        })
        .toList(growable: false);
    _partial = result.truncated || result.malformed != 0;
    if (projectJob != null) {
      _jobWindow = PbsJobWindowSource(
        result.items.length <= pbsMaxVisibleRows
            ? result.items.map(projectJob).toList(growable: false)
            : const [],
        partial: _partial || result.items.length > pbsMaxVisibleRows,
      );
    }
  }

  bool get _syncCurrent =>
      _syncReadLive?.call() == true && !_busy && _error == null;

  void _clearSyncChoice() {
    _syncRevision++;
    _syncMark = null;
    _syncPair = null;
    _syncAttempted = false;
  }

  void _retireSyncRead({bool retainMark = false}) {
    final retained = retainMark ? _syncMark : null;
    _clearSyncChoice();
    _syncMark = retained;
    _syncRead = null;
    _syncReadLive = null;
  }

  bool _matchesJobFilter(_Row row, String query) =>
      (_jobOutcome == null || row.jobOutcome == _jobOutcome) &&
      (query.isEmpty ||
          row.title.toLowerCase().contains(query) ||
          (row.searchNamespace?.toLowerCase().contains(query) ?? false));

  bool _rowVisible(String id) {
    final query = _filter.text.trim().toLowerCase();
    return _rows
        .where((row) => _matchesJobFilter(row, query))
        .take(_visible)
        .any((row) => row.title == id);
  }

  Widget? _syncFollowButton(_Row row) {
    final read = _syncRead, obs = read?.select(row.title);
    if (obs == null || !_syncCurrent) return null;
    final revision = _syncRevision;
    final marked = identical(obs, _syncMark);
    return Semantics(
      label: 'Sync job ${row.title}',
      child: TextButton(
        key: ValueKey('pbs-sync-follow-${row.title}'),
        onPressed: () {
          if (!_syncCurrent ||
              !identical(_syncRead, read) ||
              _syncRevision != revision ||
              !_rowVisible(row.title)) {
            return;
          }
          setState(() {
            _clearSyncChoice();
            if (!marked) _syncMark = obs;
          });
        },
        child: Text(marked ? 'Cancel follow-up' : 'Follow on next Reload'),
      ),
    );
  }

  Future<void> _load({
    int visible = _pageSize,
    bool manualReload = false,
    PbsGroupCountSource? groupCount,
  }) async {
    final gateway = _gateway;
    final route = _ownerRoute;
    if (gateway == null || route == null || !_routeLive || _busy) return;
    final retainSyncMark =
        manualReload &&
        _syncCurrent &&
        _syncMark != null &&
        _rowVisible(_syncMark!.id);
    final request = ++_sequence;
    final routeEpoch = route._coverEpoch;
    bool current() =>
        _routeLive &&
        identical(route, _ownerRoute) &&
        routeEpoch == route._coverEpoch &&
        request == _sequence &&
        identical(gateway, _gateway);
    final level = _level;
    setState(() {
      _retireSnapshotComparison();
      _jobWindow = null;
      _prunePair = null;
      _retireSyncRead(retainMark: retainSyncMark);
      if (level == _PbsLevel.stores) _followStore = null;
      if (level == _PbsLevel.stores || level == _PbsLevel.namespaces) {
        _followParentAccepted = false;
      }
      _busy = true;
      _error = null;
      _rows = const [];
      _gc = null;
      _metrics = null;
      _history = null;
      _partial = false;
      // A marked row may have required Show more. Keep the same bounded
      // page depth for this single Reload, not for later ordinary reads.
      _visible = retainSyncMark
          ? _visible.clamp(_pageSize, pbsMaxVisibleRows)
          : visible;
    });
    try {
      switch (level) {
        case _PbsLevel.stores:
          final result = await gateway.open();
          if (!current()) return;
          setState(() {
            _version = result.version;
            _setRows(
              result.stores,
              (value) => (
                title: value,
                searchNamespace: null,
                subtitle: null,
                jobOutcome: null,
                pruneRules: null,
                snapshotEpochMicros: null,
                verification: null,
                open: () => _open(_PbsLevel.namespaces, store: value),
              ),
              current,
            );
          });
        case _PbsLevel.namespaces:
          final result = await gateway.namespaces(_store!);
          if (!current()) return;
          setState(() {
            _followParentAccepted = PbsSyncRead.acceptsNamespaceList(result);
            _setRows(
              result,
              (value) => (
                title: _nsLabel(value),
                searchNamespace: null,
                subtitle: null,
                jobOutcome: null,
                pruneRules: null,
                snapshotEpochMicros: null,
                verification: null,
                open: () => _open(_PbsLevel.groups, namespace: value),
              ),
              current,
            );
          });
        case _PbsLevel.groups:
          final store = _store!, namespace = _namespace!;
          final result = await gateway.groups(store, namespace);
          if (!current() ||
              _level != level ||
              _store != store ||
              _namespace != namespace) {
            return;
          }
          final countRows =
              result is PbsGroupRows &&
                  result.countScopeUsable &&
                  result.items.length <= pbsMaxVisibleRows
              ? PbsGroupRows(
                  items: List.unmodifiable(result.items),
                  countScopeUsable: true,
                  store: result.store,
                  namespace: result.namespace,
                  truncated: result.truncated,
                  malformed: result.malformed,
                )
              : null;
          setState(
            () => _setRows(
              result,
              (value) => (
                title: '${value.type}/${value.id}',
                searchNamespace: null,
                subtitle: value.count == null
                    ? null
                    : '${value.count} reported snapshots',
                jobOutcome: null,
                pruneRules: null,
                snapshotEpochMicros: null,
                verification: null,
                open: () => _open(
                  _PbsLevel.snapshots,
                  group: value,
                  groupCount:
                      countRows != null &&
                          _rowVisible('${value.type}/${value.id}')
                      ? PbsGroupCountSource.capture(
                          countRows,
                          store: store,
                          namespace: namespace,
                          group: value,
                        )
                      : null,
                ),
              ),
              current,
            ),
          );
        case _PbsLevel.verificationJobs:
          final result = await gateway.verificationJobs(_store!);
          if (!current()) return;
          setState(
            () => _setRows(
              result,
              (value) => (
                title: value.id,
                searchNamespace: _nsLabel(value.namespace),
                subtitle: [
                  'Configured namespace: ${_nsLabel(value.namespace)}',
                  ..._jobReportLines(value.report),
                  if (value.report.incomplete)
                    'Some details could not be confirmed.',
                ].join('\n'),
                jobOutcome: value.report.outcome,
                pruneRules: null,
                snapshotEpochMicros: null,
                verification: null,
                open: null,
              ),
              current,
              projectJob: (value) =>
                  (id: value.id, nextAt: value.report.nextAt, scheduling: null),
            ),
          );
        case _PbsLevel.syncJobs:
          final store = _store!;
          final result = await gateway.syncJobs(store);
          final receivedAt = DateTime.timestamp();
          bool live() =>
              current() &&
              _level == level &&
              _store == store &&
              _followStore == store &&
              _followParentAccepted;
          if (!current() || _level != level || _store != store) return;
          setState(() {
            final marked = _syncMark;
            _clearSyncChoice();
            _setRows(
              result,
              (value) => (
                title: value.id,
                searchNamespace: _nsLabel(value.namespace),
                subtitle: [
                  'Local namespace: ${_nsLabel(value.namespace)}',
                  switch (value.direction) {
                    PbsSyncDirection.pull => 'Pull into this datastore',
                    PbsSyncDirection.push => 'Push from this datastore',
                    PbsSyncDirection.unconfirmed => 'Direction not confirmed',
                  },
                  ..._jobReportLines(value.report),
                  if (value.report.incomplete)
                    'Some details could not be confirmed.',
                ].join('\n'),
                jobOutcome: value.report.outcome,
                pruneRules: null,
                snapshotEpochMicros: null,
                verification: null,
                open: null,
              ),
              current,
              projectJob: (value) =>
                  (id: value.id, nextAt: value.report.nextAt, scheduling: null),
            );
            if (live()) {
              final read = PbsSyncRead(store, receivedAt, result);
              _syncRead = read;
              _syncReadLive = live;
              if (marked != null) {
                _syncAttempted = true;
                if (_rowVisible(marked.id)) _syncPair = read.compare(marked);
              }
            }
          });
        case _PbsLevel.pruneJobs:
          final store = _store!;
          final result = await gateway.pruneJobs(store);
          if (!current() || _store != store || _level != level) return;
          setState(() {
            _prunePair = PbsPrunePairSource(result);
            _setRows(
              result,
              (value) => (
                title: value.id,
                searchNamespace: _nsLabel(value.namespace),
                subtitle: _pruneJobSubtitle(value),
                jobOutcome: value.report.outcome,
                pruneRules: value.rules,
                snapshotEpochMicros: null,
                verification: null,
                open: null,
              ),
              current,
              projectJob: (value) => (
                id: value.id,
                nextAt: value.report.nextAt,
                scheduling: value.scheduling,
              ),
            );
          });
        case _PbsLevel.usageHistory:
          final store = _store!;
          final result = await gateway.usageHistory(store);
          if (!current() || _level != level || _store != store) return;
          setState(() => _history = result);
        case _PbsLevel.storageMetrics:
          final store = _store!;
          final result = await gateway.storageMetrics(store);
          if (!current() || _level != level || _store != store) return;
          setState(() => _metrics = result);
        case _PbsLevel.garbageCollection:
          final result = await gateway.garbageCollectionStatus(_store!);
          if (!current()) return;
          setState(() => _gc = result);
        case _PbsLevel.snapshots:
          final store = _store!;
          final namespace = _namespace!;
          final group = _group!;
          final result = await gateway.snapshots(store, namespace, group);
          if (!current() ||
              _level != level ||
              _store != store ||
              _namespace != namespace ||
              _group != group) {
            return;
          }
          setState(() {
            _snapshotComparison = _SnapshotComparisonScope(
              sequence: request,
              routeEpoch: routeEpoch,
              store: store,
              namespace: namespace,
              group: group,
              window: PbsSnapshotPairWindow(result),
              dayIndex: PbsSnapshotDayIndex.fromRows(result),
              counts: groupCount?.compareChild(
                result,
                store: store,
                namespace: namespace,
                group: group,
              ),
            );
            _setRows(
              result,
              (value) => (
                title: _utcTimestamp(value.time),
                searchNamespace: null,
                subtitle: _snapshotSubtitle(value),
                verification: value.verification,
                jobOutcome: null,
                pruneRules: null,
                snapshotEpochMicros: value.time.microsecondsSinceEpoch,
                open: null,
              ),
              current,
            );
          });
      }
    } on PbsFailure catch (error) {
      if (!current()) return;
      if (_version == null ||
          error.kind == PbsFailureKind.authentication ||
          error.kind == PbsFailureKind.tls ||
          error.kind == PbsFailureKind.redirect) {
        _disconnect(error: error.message);
      } else {
        setState(() {
          _retireSyncRead();
          _error = error.message;
        });
      }
    } catch (_) {
      if (!current()) return;
      if (_version == null) {
        _disconnect(error: 'Could not open the PBS connection.');
      } else {
        setState(() {
          _retireSyncRead();
          _error = 'Could not read this item from PBS.';
        });
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _open(
    _PbsLevel level, {
    String? store,
    String? namespace,
    PbsGroup? group,
    PbsGroupCountSource? groupCount,
  }) {
    if (_busy ||
        _gateway == null ||
        _version == null ||
        level.parent != _level) {
      return;
    }
    final allowFollowStore =
        store != null &&
        _level == _PbsLevel.stores &&
        !_partial &&
        _rowVisible(store) &&
        PbsSyncRead.acceptsStore(_rows.map((row) => row.title), store);
    FocusScope.of(context).unfocus();
    _parentPositions.add((query: _filter.text, visible: _visible));
    _filter.clear();
    setState(() {
      _level = level;
      if (store != null) {
        _store = store;
        // An uncertain parent roster cannot sponsor a follow-up. The
        // existing browser and its scoped reads remain available unchanged.
        _followStore = allowFollowStore ? store : null;
      }
      if (namespace != null) _namespace = namespace;
      if (group != null) _group = group;
    });
    unawaited(_load(groupCount: groupCount));
  }

  void _up() {
    final gateway = _gateway;
    final previous = _level.parent;
    if (gateway == null || previous == null) return;
    if (_busy) {
      _sequence++;
      gateway.cancelPendingRead();
    }
    FocusScope.of(context).unfocus();
    final position = _parentPositions.removeLast();
    _filter.text = position.query;
    setState(() {
      _retireSnapshotComparison();
      _jobWindow = null;
      _prunePair = null;
      _retireSyncRead();
      _busy = false;
      _level = previous;
      _verification = null;
      _jobOutcome = null;
      _group = null;
      if (previous != _PbsLevel.groups) _namespace = null;
      if (previous == _PbsLevel.stores) _store = null;
    });
    unawaited(_load(visible: position.visible));
  }

  String _snapshotSubtitle(PbsSnapshot snapshot) => [
    switch (snapshot.verification) {
      PbsVerification.passed => 'Verification: passed',
      PbsVerification.failed => 'Verification: failed',
      PbsVerification.notReported => 'Verification: not reported',
      PbsVerification.unrecognized => 'Verification: unrecognized result',
    },
    if (snapshot.protected == true) 'Protected',
    if (snapshot.reportedSizeBytes case final size?)
      'Reported size: ${formatBytes(size)}',
  ].join('\n');

  String _nsLabel(String value) => value.isEmpty ? 'Root namespace' : value;

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Required' : null;

  bool _presetCurrent(int epoch, PbsPresetRepository repository) =>
      _formCurrent(epoch) && identical(widget.presetRepository, repository);

  void _usePreset(
    PbsEndpointPreset preset,
    PbsPresetSnapshot snapshot,
    PbsPresetRepository repository,
    int epoch,
  ) {
    if (!_presetCurrent(epoch, repository) ||
        _presetBusy ||
        !identical(snapshot, repository.snapshot)) {
      return;
    }
    FocusScope.of(context).unfocus();
    _disconnect(repaint: false);
    setState(() => _address.text = preset.address);
  }

  Future<void> _savePreset(
    PbsPresetRepository repository,
    PbsPresetSnapshot snapshot,
    int epoch,
  ) async {
    if (!_presetCurrent(epoch, repository) || _presetBusy || !_editingPreset) {
      return;
    }
    final PbsEndpointPreset preset;
    try {
      preset = PbsEndpointPreset.create(
        address: _address.text,
        label: _presetLabel.text,
      );
    } on FormatException catch (error) {
      setState(() => _presetMessage = error.message);
      return;
    }
    FocusScope.of(context).unfocus();
    await _mutatePreset(
      repository,
      epoch,
      adding: true,
      write: () {
        return repository.save(
          preset,
          expected: snapshot,
          isCurrent: () => _presetCurrent(epoch, repository),
        );
      },
    );
  }

  Future<void> _removePreset(
    PbsPresetRepository repository,
    PbsPresetSnapshot snapshot,
    PbsEndpointPreset preset,
    int epoch,
  ) async {
    if (!_presetCurrent(epoch, repository) ||
        _presetBusy ||
        !identical(snapshot, repository.snapshot)) {
      return;
    }
    if (_address.text == preset.address) {
      // Do not leave a removed preset's former draft credentials in the form.
      _disconnect(clearAddress: true, repaint: false);
    }
    final activeEpoch = _formEpoch;
    await _mutatePreset(
      repository,
      activeEpoch,
      adding: false,
      write: () {
        return repository.remove(
          preset,
          expected: snapshot,
          isCurrent: () => _presetCurrent(activeEpoch, repository),
        );
      },
    );
  }

  Future<void> _mutatePreset(
    PbsPresetRepository repository,
    int epoch, {
    required bool adding,
    required Future<PbsPresetChange> Function() write,
  }) async {
    setState(() {
      _presetBusy = true;
      _presetMessage = null;
    });
    final result = await write();
    if (!_presetCurrent(epoch, repository)) return;
    setState(() {
      _presetBusy = false;
      _presetMessage = switch (result) {
        PbsPresetChange.saved =>
          adding ? 'Address saved on this device.' : 'Saved address removed.',
        PbsPresetChange.duplicate => 'This HTTPS address is already saved.',
        PbsPresetChange.full => 'Up to eight addresses can be saved.',
        PbsPresetChange.stale => 'Saved addresses changed. Try again.',
        PbsPresetChange.unavailable => 'Saved addresses are unavailable.',
        PbsPresetChange.unconfirmed =>
          'Could not confirm the change. Check the saved addresses before trying again.',
      };
      if (result == PbsPresetChange.saved && adding) {
        _editingPreset = false;
        _presetLabel.clear();
      }
    });
  }

  Future<void> _reloadPresets(PbsPresetRepository repository, int epoch) async {
    if (!_presetCurrent(epoch, repository) || _presetBusy) return;
    setState(() {
      _presetBusy = true;
      _presetMessage = null;
    });
    final ok = await repository.reload(
      isCurrent: () => _presetCurrent(epoch, repository),
    );
    if (!_presetCurrent(epoch, repository)) return;
    setState(() {
      _presetBusy = false;
      if (!ok) _presetMessage = 'Saved addresses are unavailable.';
    });
  }

  List<Widget> _savedAddresses(
    PbsPresetRepository repository,
    PbsPresetSnapshot snapshot,
    int epoch,
  ) {
    if (!_foreground) return [];
    return [
      if (snapshot.presets.isNotEmpty) ...[
        const SizedBox(height: 12),
        const SectionHeading(title: 'Saved addresses'),
        for (final (index, preset) in snapshot.presets.indexed)
          BackupLedgerRow(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preset.label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(preset.address, textDirection: TextDirection.ltr),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        key: ValueKey('pbs-preset-use-$index'),
                        onPressed: _busy || _presetBusy
                            ? null
                            : () => _usePreset(
                                preset,
                                snapshot,
                                repository,
                                epoch,
                              ),
                        child: const Text('Use address'),
                      ),
                      TextButton(
                        key: ValueKey('pbs-preset-remove-$index'),
                        onPressed: _busy || _presetBusy
                            ? null
                            : () => unawaited(
                                _removePreset(
                                  repository,
                                  snapshot,
                                  preset,
                                  epoch,
                                ),
                              ),
                        child: const Text('Remove'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
      if (!snapshot.available) ...[
        const Text(
          'Saved addresses are unavailable. You can still enter an address manually.',
        ),
        TextButton(
          onPressed: _busy || _presetBusy
              ? null
              : () => unawaited(_reloadPresets(repository, epoch)),
          child: const Text('Reload saved addresses'),
        ),
      ],
    ];
  }

  List<Widget> _presetEditor(
    PbsPresetRepository repository,
    PbsPresetSnapshot snapshot,
    int epoch,
  ) {
    if (!_foreground) return [];
    return [
      if (_presetMessage case final message?)
        Semantics(liveRegion: true, child: Text(message)),
      if (snapshot.available)
        if (_editingPreset) ...[
          const SizedBox(height: 6),
          TextField(
            key: const Key('pbs-preset-label'),
            controller: _presetLabel,
            enabled: !_busy && !_presetBusy,
            maxLength: 48,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            decoration: const InputDecoration(
              labelText: 'Address label',
              counterText: '',
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                key: const Key('pbs-preset-save'),
                onPressed: _busy || _presetBusy
                    ? null
                    : () => unawaited(_savePreset(repository, snapshot, epoch)),
                child: const Text('Save address'),
              ),
              TextButton(
                onPressed: _busy || _presetBusy
                    ? null
                    : () {
                        if (!_presetCurrent(epoch, repository)) return;
                        setState(() {
                          _editingPreset = false;
                          _presetLabel.clear();
                          _presetMessage = null;
                        });
                      },
                child: const Text('Cancel'),
              ),
            ],
          ),
        ] else
          TextButton(
            key: const Key('pbs-preset-add'),
            onPressed: _busy || _presetBusy
                ? null
                : () {
                    if (!_presetCurrent(epoch, repository)) return;
                    setState(() {
                      _editingPreset = true;
                      _presetMessage = null;
                    });
                  },
            child: const Text('Save address on this device'),
          ),
    ];
  }

  Widget _connectPane() {
    final repository = widget.presetRepository;
    final snapshot = repository?.snapshot;
    final epoch = _formEpoch;
    return Form(
      key: _form,
      child: ListView(
        key: const Key('pbs-connect-list'),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          const SectionHeading(
            title: 'Connect to PBS 4.2',
            trailing: 'PBS / CONNECTION',
          ),
          const Divider(height: 12),
          const Text(
            'Read-only. Tokens and sessions are not saved. '
            'PBS always checks the server certificate.',
          ),
          if (repository != null && snapshot != null)
            ..._savedAddresses(repository, snapshot, epoch),
          const SizedBox(height: 16),
          TextFormField(
            key: const Key('pbs-address'),
            controller: _address,
            textDirection: TextDirection.ltr,
            enabled: _foreground && !_busy && !_presetBusy,
            onChanged: _addressEdited,
            maxLength: 300,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            validator: _required,
            decoration: const InputDecoration(
              labelText: 'PBS HTTPS address',
              hintText: 'pbs.example:8007',
              counterText: '',
            ),
          ),
          if (repository != null && snapshot != null)
            ..._presetEditor(repository, snapshot, epoch),
          const SizedBox(height: 12),
          TextFormField(
            key: const Key('pbs-token'),
            controller: _token,
            enabled: _foreground && !_busy && !_presetBusy,
            maxLength: 192,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            textInputAction: TextInputAction.next,
            validator: _required,
            decoration: const InputDecoration(
              labelText: 'PBS token ID',
              hintText: 'user@pbs!virt',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const Key('pbs-secret'),
            controller: _secret,
            enabled: _foreground && !_busy && !_presetBusy,
            maxLength: 256,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            textInputAction: TextInputAction.done,
            validator: _required,
            onFieldSubmitted: (_) => unawaited(_connect(epoch)),
            decoration: const InputDecoration(
              labelText: 'Token secret',
              counterText: '',
            ),
          ),
          const SizedBox(height: 16),
          if (_error case final message?)
            MessageCard(text: message, tone: MessageTone.warning),
          FilledButton.icon(
            key: const Key('pbs-connect'),
            onPressed: !_foreground || _busy || _presetBusy
                ? null
                : () => unawaited(_connect(epoch)),
            icon: const Icon(Icons.login_rounded),
            label: Text(_busy ? 'Connecting…' : 'Connect to PBS'),
          ),
          if (_busy)
            TextButton(
              onPressed: () => _disconnect(),
              child: const Text('Cancel'),
            ),
        ],
      ),
    );
  }

  Widget _reportFilter<T extends Enum>({
    required MenuController controller,
    required String prefix,
    required String title,
    required String tooltip,
    required List<T> values,
    required T? selected,
    required String Function(T) label,
    required ValueChanged<T?> update,
  }) {
    final sequence = _sequence;
    final level = _level;
    String choiceLabel(T? value) =>
        value == null ? 'All results' : label(value);
    // These are local view filters, not routes that may cover the browser's
    // authority. A real Navigator cover still invalidates the owner epoch.
    bool current() => _routeLive && sequence == _sequence && _level == level;
    final menuWidth = (MediaQuery.sizeOf(context).width - 24)
        .clamp(0.0, 360.0)
        .toDouble();
    return MenuAnchor(
      controller: controller,
      consumeOutsideTap: true,
      crossAxisUnconstrained: false,
      style: MenuStyle(
        maximumSize: WidgetStatePropertyAll(Size(menuWidth, double.infinity)),
      ),
      menuChildren: [
        for (final state in <T?>[null, ...values])
          MenuItemButton(
            autofocus: selected == state,
            leadingIcon: selected == state
                ? const Icon(Icons.check)
                : const SizedBox(width: 20),
            onPressed: () {
              if (!current()) return;
              setState(() {
                update(state);
                _visible = _pageSize;
              });
            },
            child: Semantics(
              selected: selected == state,
              child: Text(
                choiceLabel(state),
                key: ValueKey('$prefix-${state?.name ?? 'all'}'),
              ),
            ),
          ),
      ],
      builder: (context, menu, child) => Tooltip(
        message: tooltip,
        child: ListTile(
          key: Key('$prefix-filter'),
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          subtitle: Text(choiceLabel(selected)),
          trailing: const Icon(Icons.arrow_drop_down),
          onTap: () {
            if (!current()) return;
            if (menu.isOpen) {
              menu.close();
            } else {
              menu.open();
            }
          },
        ),
      ),
    );
  }

  String _jobOutcomeLabel(PbsJobOutcome value) => switch (value) {
    PbsJobOutcome.completed => 'Completed',
    PbsJobOutcome.warnings => 'Completed with warnings',
    PbsJobOutcome.other => 'Other result reported',
    PbsJobOutcome.notReported => 'Not reported',
    PbsJobOutcome.unrecognized => 'Could not be confirmed',
  };

  String _utcTimestamp(DateTime value) =>
      '${value.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

  List<String> _jobReportLines(PbsJobReport status, {bool showNext = true}) {
    String timestamp(DateTime? value) =>
        value == null ? 'Not reported' : _utcTimestamp(value);
    return [
      'Last result: ${_jobOutcomeLabel(status.outcome)}',
      'Last completion: ${timestamp(status.endedAt)}',
      if (showNext) 'Next time reported by PBS: ${timestamp(status.nextAt)}',
    ];
  }

  String _pruneJobSubtitle(PbsPruneJob job) => [
    'Configured namespace: ${_nsLabel(job.namespace)}',
    switch (job.scheduling) {
      PbsPruneScheduling.enabled => 'Scheduling: Configured, not validated',
      PbsPruneScheduling.disabled => 'Scheduling: Disabled',
      PbsPruneScheduling.unconfirmed => 'Scheduling: Not confirmed',
    },
    ..._jobReportLines(
      job.report,
      showNext: job.scheduling == PbsPruneScheduling.enabled,
    ),
    if (job.report.incomplete) 'Some details could not be confirmed.',
  ].join('\n');

  List<Widget> _usageEvidence(PbsUsageHistory history) => [
    const Text(
      'Past week requested. PBS reports average used space on the local filesystem, which may be shared. For S3-backed storage this measures the local cache filesystem, not the bucket.',
    ),
    const SizedBox(height: 8),
    if (history.omitted > 0)
      Text(
        'Returned rows without usable unique measurements: ${history.omitted}',
      ),
    if (history.first case final first?) ...[
      Text('Usable observations: ${history.usable}'),
      Text(
        'First observed: ${formatBytes(first.used.round())} · ${_utcTimestamp(first.time)}',
      ),
      if (history.last case final last? when history.usable > 1)
        Text(
          'Last observed: ${formatBytes(last.used.round())} · ${_utcTimestamp(last.time)}',
        ),
      const SizedBox(height: 12),
      const SectionHeading(title: 'Daily observed ranges'),
      const Text(
        'Lowest and highest reported bucket averages, grouped by UTC date. Only returned observations are counted. Missing intervals may be absent altogether; no values are filled in.',
      ),
      PbsUsageChart(history: history),
      for (final day in history.days.reversed)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(
            container: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${day.date.toIso8601String().split("T").first}: ${formatBytes(day.low.round())} to ${formatBytes(day.high.round())} · ${day.count} ${day.count == 1 ? "observation" : "observations"}',
                ),
                if (day.low != day.low.roundToDouble() ||
                    day.high != day.high.roundToDouble() ||
                    day.high >= 1024)
                  Text(
                    'In bytes: ${PbsUsageChart.bytes(day.low)} to ${PbsUsageChart.bytes(day.high)} B',
                  ),
              ],
            ),
          ),
        ),
    ] else
      const MessageCard(
        text: 'No usable filesystem usage observations were reported.',
      ),
  ];

  List<Widget> _storageEvidence(PbsStorageMetrics metrics) => [
    SectionHeading(
      title: switch (metrics.backend) {
        PbsStorageBackend.filesystem => 'Local datastore filesystem',
        PbsStorageBackend.s3 => 'Local cache filesystem',
        PbsStorageBackend.unconfirmed => 'Storage backend unconfirmed',
      },
    ),
    const Text(
      'PBS reports the filesystem that hosts this datastore. It can be shared. '
      'These figures are not a datastore quota or a restore capacity check.',
    ),
    if (metrics.capacity case final local?) ...[
      const SizedBox(height: 8),
      Text('Total: ${formatBytes(local.total)}'),
      Text('Used: ${formatBytes(local.used)}'),
      Text('Available: ${formatBytes(local.available)}'),
    ] else
      const MessageCard(text: 'Filesystem capacity unavailable.'),
    if (metrics.backend == PbsStorageBackend.s3) ...[
      const SizedBox(height: 14),
      const SectionHeading(title: 'S3 activity counters'),
      const Text(
        'These are reported transfers and requests, not bucket usage, free space '
        'or cost. The counting period is not reported.',
      ),
      const SizedBox(height: 8),
      if (metrics.traffic case final s3?) ...[
        Text('Downloaded: ${formatBytes(s3.downloaded)}'),
        Text('Uploaded: ${formatBytes(s3.uploaded)}'),
        Text('GET requests: ${s3.gets}'),
        Text('HEAD requests: ${s3.heads}'),
        Text('PUT requests: ${s3.puts}'),
        Text('POST requests: ${s3.posts}'),
        Text('DELETE requests: ${s3.deletes}'),
      ] else
        const MessageCard(text: 'S3 activity counters unavailable.'),
    ],
  ];

  List<Widget> _gcEvidence(PbsGarbageCollectionStatus status) {
    return [
      const Text(
        'Read-only status reported by PBS. It does not verify backups or test restores.',
      ),
      const SizedBox(height: 8),
      if (status.incomplete)
        const MessageCard(
          text: 'Some garbage collection details were absent or unusable.',
          tone: MessageTone.warning,
        ),
      BackupLedgerRow(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final line in _jobReportLines(status))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(line),
                ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _browserPane() {
    final sequence = _sequence;
    final syncRevision = _syncRevision;
    final jobWindow = _jobWindow;
    final prunePair = _prunePair;
    final jobLevel = _level,
        jobStore = _store,
        jobRoute = _ownerRoute,
        jobGateway = _gateway;
    final jobEpoch = jobRoute?._coverEpoch;
    final loadedComparison = _snapshotComparison;
    final scope =
        loadedComparison != null && _comparisonCurrent(loadedComparison)
        ? loadedComparison
        : null;
    final comparison = scope != null && scope.window.comparableCount >= 2
        ? scope
        : null;
    final comparisonEpoch = _comparisonEpoch;
    final reviewEpoch = _encryptionReviewEpoch;
    final evidence = <_Row, PbsSnapshotContents?>{
      if (scope != null && _encryptionReviewOpen)
        for (final row in _rows) row: _encryptionEvidence(scope, row),
    };
    final counts = evidence.values;
    bool matchesEncryption(_Row row) => switch (_encryptionFilter) {
      PbsEncryptionFilter.all => true,
      PbsEncryptionFilter.encrypted =>
        evidence[row]?.hasReportedEncryption == true,
      PbsEncryptionFilter.uncertain =>
        evidence[row]?.encryptionUncertain == true,
    };
    final pair = comparison?.window.compare(_selectedSnapshots);
    final query = _filter.text.trim().toLowerCase();
    // Pending and denied reads never expose an older result.
    final showResults = !_busy && _error == null;
    final compact = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final jobView =
        _level == _PbsLevel.verificationJobs ||
        _level == _PbsLevel.pruneJobs ||
        _level == _PbsLevel.syncJobs;
    final matches = _rows
        .where(
          (row) =>
              matchesEncryption(row) &&
              (_verification == null || row.verification == _verification) &&
              _matchesJobFilter(row, query),
        )
        .toList(growable: false);
    return ListView(
      key: ValueKey('pbs-${_level.name}'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      children: [
        // In large type keep the original compact location/toolbar order.
        // Don't make operators cross a display-sized title to reload or go up.
        if (compact)
          Text('PBS $_version · $_server')
        else
          WorkspaceIntro(
            icon: _level.icon,
            eyebrow: 'PBS / READ ONLY',
            title: _level.label,
            description: 'PBS $_version · $_server',
          ),
        if (_store case final store?) Text('Datastore: $store'),
        if (_namespace case final namespace?)
          Text('Namespace: ${_nsLabel(namespace)}'),
        if (_group case final group?) Text('Group: ${group.type}/${group.id}'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (_level != _PbsLevel.stores)
              OutlinedButton.icon(
                key: const Key('pbs-up'),
                onPressed: () {
                  if (_routeLive && sequence == _sequence) _up();
                },
                icon: const Icon(Icons.arrow_upward_rounded),
                label: const Text('Up one level'),
              ),
            TextButton.icon(
              key: const Key('pbs-reload'),
              onPressed: _busy
                  ? null
                  : () {
                      if (_routeLive &&
                          sequence == _sequence &&
                          (_level != _PbsLevel.syncJobs ||
                              _syncRevision == syncRevision)) {
                        unawaited(_load(manualReload: true));
                      }
                    },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Reload'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_busy)
          const LinearProgressIndicator(semanticsLabel: 'Reading from PBS')
        else if (_error case final message?)
          MessageCard(text: message, tone: MessageTone.warning),
        if (_level == _PbsLevel.namespaces)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final (level, key, label) in const [
                  (
                    _PbsLevel.garbageCollection,
                    'pbs-gc-status',
                    'Read garbage collection status',
                  ),
                  (
                    _PbsLevel.verificationJobs,
                    'pbs-verification-jobs',
                    'Read verification jobs',
                  ),
                  (_PbsLevel.pruneJobs, 'pbs-prune-jobs', 'Read prune jobs'),
                  (_PbsLevel.syncJobs, 'pbs-sync-jobs', 'Read sync jobs'),
                  (
                    _PbsLevel.storageMetrics,
                    'pbs-storage-metrics',
                    'Read storage metrics',
                  ),
                  (
                    _PbsLevel.usageHistory,
                    'pbs-usage-history',
                    'Read usage history',
                  ),
                ])
                  OutlinedButton.icon(
                    key: Key(key),
                    onPressed: _busy
                        ? null
                        : () {
                            if (mounted &&
                                sequence == _sequence &&
                                _level == _PbsLevel.namespaces) {
                              _open(level);
                            }
                          },
                    icon: Icon(level.icon),
                    label: Text(label),
                  ),
              ],
            ),
          ),
        if (compact)
          SectionHeading(title: _level.label, trailing: 'PBS / READ ONLY')
        else
          const Divider(height: 16),
        const SizedBox(height: 8),
        if (_history case final history? when showResults)
          ..._usageEvidence(history)
        else if (_metrics case final metrics? when showResults)
          ..._storageEvidence(metrics)
        else if (_gc case final status? when showResults)
          ..._gcEvidence(status)
        else if (showResults) ...[
          if (_partial)
            const MessageCard(
              text:
                  'Some response rows were omitted or exceed this preview’s limit.',
              tone: MessageTone.warning,
            ),
          if (_level == _PbsLevel.verificationJobs) ...[
            const Text(
              'A job result does not verify any particular snapshot or test a restore.',
            ),
            const SizedBox(height: 8),
          ],
          if (_level == _PbsLevel.syncJobs) ...[
            const Text(
              'A sync job result does not confirm which backups were copied, their integrity, or whether they can be restored.',
            ),
            const SizedBox(height: 8),
          ],
          if (_syncCurrent && (_syncMark != null || _syncAttempted))
            PbsSyncFollowupPanel(
              marked: _syncMark,
              pair: _syncPair,
              attempted: _syncAttempted,
              outcomeLabel: _jobOutcomeLabel,
            ),
          if (_level == _PbsLevel.pruneJobs) ...[
            const Text(
              'Read-only status. It does not predict which snapshots will be removed or how much space will be freed.',
            ),
            const SizedBox(height: 8),
          ],
          if (prunePair != null &&
              jobStore != null &&
              jobLevel == _PbsLevel.pruneJobs)
            PbsPrunePairPanel(
              key: ObjectKey(prunePair),
              source: prunePair,
              store: jobStore,
              firstMenu: _pruneFirstMenu,
              secondMenu: _pruneSecondMenu,
              isCurrent: () =>
                  _routeLive &&
                  !_busy &&
                  _error == null &&
                  sequence == _sequence &&
                  identical(prunePair, _prunePair) &&
                  identical(jobRoute, _ownerRoute) &&
                  jobEpoch == _ownerRoute?._coverEpoch &&
                  identical(jobGateway, _gateway) &&
                  jobGateway != null &&
                  _level == _PbsLevel.pruneJobs &&
                  _store == jobStore,
            ),
          if (showResults && jobView && jobWindow != null && jobStore != null)
            PbsJobWindowPanel(
              key: ObjectKey(jobWindow),
              source: jobWindow,
              family: jobLevel.label,
              store: jobStore,
              isPrune: jobLevel == _PbsLevel.pruneJobs,
              isCurrent: () =>
                  _routeLive &&
                  !_busy &&
                  _error == null &&
                  sequence == _sequence &&
                  identical(jobRoute, _ownerRoute) &&
                  jobEpoch == _ownerRoute?._coverEpoch &&
                  identical(jobGateway, _gateway) &&
                  jobGateway != null &&
                  _level == jobLevel &&
                  _store == jobStore &&
                  identical(jobWindow, _jobWindow),
            ),
          if (_level == _PbsLevel.snapshots && _rows.isNotEmpty) ...[
            const Text('Reported by PBS. A pass is not a restore test.'),
            const SizedBox(height: 8),
          ],
          if (_rows.length > 1 || query.isNotEmpty) ...[
            TextField(
              key: const Key('pbs-filter'),
              controller: _filter,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              maxLength: 128,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {
                _clearSyncChoice();
                _handoffEpoch++;
                _visible = _pageSize;
              }),
              decoration: InputDecoration(
                labelText: jobView
                    ? 'Job ID or namespace'
                    : 'Filter loaded results',
                prefixIcon: const Icon(Icons.search_rounded),
                counterText: '',
                suffixIcon: _filter.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear filter',
                        onPressed: () => setState(() {
                          _clearSyncChoice();
                          _handoffEpoch++;
                          _filter.clear();
                          _visible = _pageSize;
                        }),
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (_level == _PbsLevel.snapshots &&
              (_rows.length > 1 || _verification != null))
            _reportFilter<PbsVerification>(
              controller: _verificationMenu,
              prefix: 'pbs-verification',
              title: 'Verification',
              tooltip: 'Filter by reported verification',
              values: PbsVerification.values,
              selected: _verification,
              label: (value) => switch (value) {
                PbsVerification.passed => 'Passed',
                PbsVerification.failed => 'Failed',
                PbsVerification.notReported => 'Not reported',
                PbsVerification.unrecognized => 'Unrecognized',
              },
              update: (value) {
                _handoffEpoch++;
                _verification = value;
              },
            ),
          if (jobView && (_rows.length > 1 || _jobOutcome != null))
            _reportFilter<PbsJobOutcome>(
              controller: _jobOutcomeMenu,
              prefix: 'pbs-job-outcome',
              title: 'Last job result',
              tooltip: 'Filter by last reported job result',
              values: PbsJobOutcome.values,
              selected: _jobOutcome,
              label: _jobOutcomeLabel,
              update: (value) {
                _clearSyncChoice();
                _jobOutcome = value;
              },
            ),
          if (scope != null && _rows.isNotEmpty)
            PbsEncryptionReviewPanel(
              key: ValueKey(('pbs-encryption-review', scope)),
              open: _encryptionReviewOpen,
              reportedEncrypted: counts
                  .where((row) => row?.hasReportedEncryption == true)
                  .length,
              uncertain: counts
                  .where((row) => row?.encryptionUncertain == true)
                  .length,
              withheld: counts.where((row) => row == null).length,
              partial: _partial,
              filter: _encryptionFilter,
              onToggle: () => _changeEncryptionReview(scope, reviewEpoch),
              onFilter: (filter) =>
                  _changeEncryptionReview(scope, reviewEpoch, filter: filter),
            ),
          if (_rows.isEmpty)
            MessageCard(
              text: _partial
                  ? 'No usable ${_level.label.toLowerCase()} in this response.'
                  : 'No ${_level.label.toLowerCase()} visible to this token.',
              tone: _partial ? MessageTone.warning : MessageTone.neutral,
            )
          else if (matches.isEmpty)
            const MessageCard(text: 'No matches in the loaded results.'),
          if (scope != null)
            PbsIncidentTimePanel(
              key: ObjectKey(scope),
              window: scope.window,
              partial: _partial,
              isCurrent: () => _comparisonCurrent(scope),
            ),
          if (scope != null)
            PbsSnapshotDaysPanel(
              key: ValueKey(('pbs-snapshot-days', scope)),
              index: scope.dayIndex,
              isCurrent: () => _comparisonCurrent(scope),
            ),
          if (scope != null)
            if (scope.counts case final counts?)
              PbsSnapshotCountPanel(
                key: ValueKey(('pbs-snapshot-counts', scope)),
                counts: counts,
                isCurrent: () => _comparisonCurrent(scope),
              ),
          if (comparison != null) ...[
            const SizedBox(height: 8),
            const SectionHeading(title: 'Compare recovery points'),
            Text(
              _selectedSnapshots.isEmpty
                  ? 'Select two snapshots from this loaded response.'
                  : '${_selectedSnapshots.length} of 2 points selected.',
            ),
            if (_selectedSnapshots.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const Key('pbs-clear-snapshot-comparison'),
                  onPressed: () =>
                      _clearComparison(comparison, comparisonEpoch),
                  child: const Text('Clear selection'),
                ),
              ),
            if (pair != null)
              PbsSnapshotComparisonPanel(
                key: const Key('pbs-snapshot-comparison'),
                pair: pair,
                partial: _partial,
              ),
          ],
          for (final row in matches.take(_visible))
            _resultRow(row, scope, comparisonEpoch, encryption: evidence[row]),
          if (matches.length > _visible)
            OutlinedButton(
              onPressed: () => setState(() => _visible += _pageSize),
              child: const Text('Show more'),
            ),
        ],
      ],
    );
  }

  Widget _resultRow(
    _Row row,
    _SnapshotComparisonScope? comparison,
    int epoch, {
    PbsSnapshotContents? encryption,
  }) {
    final time = row.snapshotEpochMicros;
    final canInspect =
        comparison != null && time != null && comparison.window.canSelect(time);
    final expanded = canInspect && _inspectedSnapshot == time;
    void toggleContents() {
      if (!canInspect ||
          !_comparisonCurrent(comparison) ||
          _comparisonEpoch != epoch) {
        return;
      }
      setState(() {
        _comparisonEpoch++;
        _handoffEpoch++;
        _inspectedSnapshot = expanded ? null : time;
      });
    }

    // Use the original leading-icon footprint: a trailing action would squeeze
    // the timestamp and status on narrow displays at large text sizes.
    final hint = expanded ? 'Hide reported contents' : 'Show reported contents';
    final tile = ListTile(
      key: canInspect ? ValueKey('pbs-inspect-snapshot-$time') : null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      leading: canInspect
          ? Tooltip(
              message: hint,
              child: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            )
          : Icon(_level.icon),
      title: Text(row.title),
      subtitle: row.subtitle == null ? null : Text(row.subtitle!),
      trailing: row.open == null
          ? null
          : const Icon(Icons.chevron_right_rounded),
      onTap: canInspect ? toggleContents : row.open,
    );
    if (row.pruneRules case final rules?) {
      final generation = _sequence;
      return BackupLedgerRow(
        key: ValueKey((generation, row.title)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            tile,
            PbsPruneRulesPanel(
              jobId: row.title,
              rules: rules,
              isCurrent: () =>
                  _routeLive &&
                  _level == _PbsLevel.pruneJobs &&
                  _sequence == generation,
            ),
          ],
        ),
      );
    }
    if (!canInspect) {
      final follow = _syncFollowButton(row);
      if (follow == null) return BackupLedgerRow(child: tile);
      return BackupLedgerRow(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [tile, follow],
        ),
      );
    }
    final selected = _selectedSnapshots.contains(time);
    final handoffEpoch = _handoffEpoch;
    final point = expanded && _handoffCurrent(comparison, time, handoffEpoch)
        ? comparison.window.snapshotAt(time)
        : null;
    final handoff = point == null
        ? null
        : buildPbsSnapshotHandoff(
            reportedAt: point.time,
            verification: point.verification,
            protection: point.protected,
          );
    return BackupLedgerRow(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tile,
          if (encryption != null) PbsEncryptionReading(contents: encryption),
          if (expanded)
            PbsSnapshotContentsPanel(
              key: ValueKey('pbs-snapshot-contents-$time'),
              contents:
                  comparison.contents[time] ?? PbsSnapshotContents.notReported,
            ),
          if (handoff != null)
            PbsSnapshotHandoffPanel(
              key: ValueKey(('pbs-handoff', comparison, time, handoffEpoch)),
              text: handoff,
              isCurrent: () => _handoffCurrent(comparison, time, handoffEpoch),
              copyBusy: _handoffCopying,
              copy: () =>
                  _copySnapshotHandoff(comparison, time, handoffEpoch, handoff),
            ),
          if (comparison.window.comparableCount >= 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Semantics(
                label: 'Recovery point ${row.title}',
                selected: selected,
                child: TextButton(
                  key: ValueKey('pbs-compare-snapshot-$time'),
                  onPressed: selected || _selectedSnapshots.length < 2
                      ? () => _toggleSnapshot(comparison, epoch, time)
                      : null,
                  child: Text(
                    selected ? 'Remove from comparison' : 'Select to compare',
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _version == null || _level == _PbsLevel.stores,
    onPopInvokedWithResult: (popped, _) {
      if (popped) return;
      for (final menu in [
        _verificationMenu,
        _jobOutcomeMenu,
        _pruneFirstMenu,
        _pruneSecondMenu,
      ]) {
        if (menu.isOpen) {
          if (_level == _PbsLevel.syncJobs) setState(_clearSyncChoice);
          menu.close();
          return;
        }
      }
      _up();
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text(
          'Backup Server',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_routeLive && _version != null)
            IconButton(
              key: const Key('pbs-disconnect'),
              onPressed: () => _disconnect(clearAddress: true),
              icon: const Icon(Icons.link_off_rounded),
              tooltip: 'Disconnect PBS',
            ),
        ],
      ),
      body: SafeArea(
        child: _routeWipePending
            ? const SizedBox.shrink()
            : _version == null
            ? _connectPane()
            : _browserPane(),
      ),
    ),
  );
}
