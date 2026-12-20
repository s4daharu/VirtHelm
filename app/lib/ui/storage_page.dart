import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/storage_demand.dart';
import 'backup_ledger_row.dart';
import 'components.dart';
import 'infrastructure_detail_frame.dart';
import 'inventory_presentation.dart';
import 'storage_history_review_card.dart';
import 'storage_node_comparison_page.dart';
import 'storage_content_page.dart';
import 'storage_demand_worksheet.dart';
import 'theme.dart';

class StoragePage extends StatefulWidget {
  const StoragePage({
    super.key,
    required this.controller,
    required this.storage,
    required this.profileId,
    required this.generation,
  });

  final AppController controller;
  final StoragePool storage;
  final String profileId;
  final int generation;

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  bool loadingMetrics = false;
  StorageMetricTimeframe metricTimeframe = StorageMetricTimeframe.hour;
  StorageMetricSeries? metricSeries;
  DateTime? _historyLoadedAt;
  String? metricError;

  ForegroundReadSession? _historySession;
  Object? _historyRequest;
  final _volumeOwner = ValueNotifier<Object>(Object());

  ForegroundReadSession? get _currentHistorySession =>
      widget.controller.storageHistorySession(
        profileId: widget.profileId,
        generation: widget.generation,
        storage: widget.storage,
      );

  @override
  void initState() {
    super.initState();
    widget.controller.rememberVisibleResource(
      context,
      widget.storage,
      profileId: widget.profileId,
      generation: widget.generation,
    );
    widget.controller.addListener(_checkHistoryScope);
  }

  @override
  void didUpdateWidget(covariant StoragePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_checkHistoryScope);
      widget.controller.addListener(_checkHistoryScope);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.profileId != widget.profileId ||
        oldWidget.generation != widget.generation ||
        oldWidget.storage.node != widget.storage.node ||
        oldWidget.storage.id != widget.storage.id) {
      _volumeOwner.value = Object();
      _clearHistory();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkHistoryScope);
    _volumeOwner.value = Object();
    _volumeOwner.dispose();
    super.dispose();
  }

  void _clearHistory() {
    _historySession = null;
    _historyRequest = null;
    loadingMetrics = false;
    metricSeries = null;
    _historyLoadedAt = null;
    metricError = null;
  }

  void _checkHistoryScope() {
    if (_historySession != null && _historySession != _currentHistorySession) {
      setState(_clearHistory);
    }
  }

  bool get _currentSession =>
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  bool get _storageLastObserved =>
      !widget.controller.isInventoryFresh ||
      widget.controller.refreshing ||
      widget.controller.storageMessage != null;

  StoragePool? currentStorage() {
    if (!_currentSession) return null;
    final matches = widget.controller.storages.where(
      (storage) =>
          storage.node == widget.storage.node &&
          storage.id == widget.storage.id,
    );
    return matches.length == 1 ? matches.single : null;
  }

  Future<void> loadMetrics() async {
    final storage = currentStorage();
    final session = _currentHistorySession;
    if (loadingMetrics || storage == null || session == null) return;
    final request = Object();
    bool current() =>
        mounted &&
        identical(_historyRequest, request) &&
        _currentHistorySession == session;
    setState(() {
      _historySession = session;
      _historyRequest = request;
      loadingMetrics = true;
      metricSeries = null;
      _historyLoadedAt = null;
      metricError = null;
    });
    try {
      final result = await widget.controller.inspectStorageMetrics(
        profileId: widget.profileId,
        generation: widget.generation,
        storage: storage,
        timeframe: metricTimeframe,
      );
      if (!current()) return;
      setState(() {
        metricSeries = result;
        _historyLoadedAt = result == null ? null : DateTime.now();
        if (result == null) {
          metricError =
              'Storage capacity data is no longer current. Refresh and try again.';
        }
      });
    } on PveFailure catch (error) {
      if (!current()) return;
      setState(() => metricError = error.message);
    } catch (_) {
      if (!current()) return;
      setState(() => metricError = 'Could not load storage capacity history.');
    } finally {
      if (current()) {
        setState(() {
          _historyRequest = null;
          loadingMetrics = false;
        });
      }
    }
  }

  void selectMetricTimeframe(StorageMetricTimeframe value) {
    if (value == metricTimeframe) return;
    setState(() {
      metricTimeframe = value;
      metricSeries = null;
      _historyLoadedAt = null;
      metricError = null;
    });
  }

  Widget _tabList({required Key key, required List<Widget> children}) =>
      RefreshIndicator(
        onRefresh: widget.controller.refresh,
        child: ListView(
          key: key,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 30),
          children: children,
        ),
      );

  Widget _overviewTab(StoragePool? storage, ColorScheme scheme) {
    final content = storage == null || storage.contentTypes.isEmpty
        ? 'Content types unavailable'
        : storage.contentTypes.join(', ');
    final notice =
        widget.controller.inventoryNotice ?? widget.controller.storageMessage;
    return _tabList(
      key: const Key('storage-overview-list'),
      children: [
        BackupLedgerRow(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'STORAGE / OBSERVATION',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.secondary,
                    letterSpacing: 1,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                ResourceIdentity(
                  icon: Icons.storage_rounded,
                  title: storage?.id ?? widget.storage.id,
                  subtitle:
                      '${storage?.node ?? widget.storage.node} • '
                      '${storage?.type ?? widget.storage.type}',
                  status: StatusChip(
                    status: storage?.stateLabel ?? 'unavailable',
                    lastObserved: storage != null && _storageLastObserved,
                  ),
                ),
                if (storage != null) ...[
                  const SizedBox(height: 12),
                  _capacitySnapshot(storage, overview: true),
                  const SizedBox(height: 12),
                  if (storage.shared == true)
                    const _InfoLabel(
                      icon: Icons.share_outlined,
                      label: 'Shared',
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'Content types',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(content, key: const Key('storage-content-types')),
                ],
                if (widget.controller.inventory != null &&
                    !_storageLastObserved) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Last refreshed ${formatAge(widget.controller.inventory!.fetchedAt)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (notice != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    notice,
                    style: TextStyle(
                      color: scheme.error,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
                if (storage == null) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Storage is no longer present in the current overview.',
                  ),
                ],
              ],
            ),
          ),
        ),
        if (storage != null)
          if (widget.controller.storageNodeComparisonScope(
                profileId: widget.profileId,
                generation: widget.generation,
                anchor: storage,
              )
              case final comparison?) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('compare-storage-node-reports'),
              icon: const Icon(Icons.compare_arrows_rounded),
              label: const Text('Compare node reports'),
              onPressed: () {
                if (!mounted ||
                    ModalRoute.of(context)?.isCurrent != true ||
                    !_currentSession) {
                  return;
                }
                openStorageNodeComparison(
                  context,
                  widget.controller,
                  comparison,
                );
              },
            ),
            if (widget.controller.inventory case final inventory?)
              if (DemandObservation.fromAccepted(
                    anchor: storage,
                    inventory: inventory,
                    pools: widget.controller.storages,
                    complete:
                        !comparison.report.partial &&
                        widget.controller.hasCurrentCapacityStorage,
                  )
                  case final observation?) ...[
                const SizedBox(height: 8),
                StorageDemandEntry(
                  app: widget.controller,
                  window: comparison,
                  inventory: inventory,
                  pool: storage,
                  observation: observation,
                ),
              ],
          ],
        if (storage != null)
          for (final installer in [true, false])
            if (widget.controller.storageContentScope(
                  storage.node,
                  storage.id,
                  installer: installer,
                )
                case final scope?) ...[
              const SizedBox(height: 12),
              Builder(
                builder: (sourceContext) {
                  final sourceTabs = DefaultTabController.maybeOf(
                    sourceContext,
                  );
                  final ownerStamp = _volumeOwner.value;
                  final controller = widget.controller;
                  return OutlinedButton.icon(
                    key: Key(
                      installer ? 'open-storage-media' : 'open-storage-volumes',
                    ),
                    icon: Icon(
                      installer
                          ? Icons.folder_open_outlined
                          : Icons.storage_outlined,
                    ),
                    label: Text(
                      installer ? 'Installer media' : 'Guest volumes',
                    ),
                    onPressed: () {
                      if (!mounted ||
                          !sourceContext.mounted ||
                          ModalRoute.of(sourceContext)?.isCurrent != true ||
                          sourceTabs == null ||
                          sourceTabs.index != 0 ||
                          !identical(_volumeOwner.value, ownerStamp) ||
                          !_currentSession ||
                          !identical(controller, widget.controller) ||
                          controller.storageContentScope(
                                storage.node,
                                storage.id,
                                installer: installer,
                              ) !=
                              scope) {
                        return;
                      }
                      Widget builder(BuildContext _) => StorageContentPage(
                        controller: controller,
                        scope: scope,
                        installer: installer,
                        volumeOrigin: installer
                            ? null
                            : (
                                tabs: sourceTabs,
                                owner: _volumeOwner,
                                stamp: ownerStamp,
                              ),
                      );
                      Navigator.of(sourceContext).push<void>(
                        installer
                            ? MaterialPageRoute<void>(builder: builder)
                            : StorageVolumeRoute(builder: builder),
                      );
                    },
                  );
                },
              ),
            ],
      ],
    );
  }

  Widget _capacitySnapshot(StoragePool storage, {bool overview = false}) {
    final appearance = Theme.of(context).textTheme;
    final usage = storage.usageFraction;
    final available = storage.available;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _storageLastObserved ? 'Last observed capacity' : 'Capacity snapshot',
          style: appearance.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          '${formatBytes(storage.used)} used of ${formatBytes(storage.total)}'
          '${usage == null ? '' : ' • ${formatPercent(usage)}'}',
          key: overview ? const Key('storage-detail-capacity') : null,
          style: appearance.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (available case final bytes? when bytes >= 0)
          Text(
            'Available: ${formatBytes(bytes)}',
            key: overview
                ? const Key('storage-detail-available')
                : const Key('storage-history-available'),
          ),
        const SizedBox(height: 8),
        UsageBar(fraction: usage, semanticsLabel: 'Storage usage'),
      ],
    );
  }

  Widget _capacityTab(StoragePool? storage) {
    if (storage == null) {
      return _tabList(
        key: const Key('storage-capacity-list'),
        children: const [
          Text(
            'Capacity history is unavailable because this storage is not in the current overview.',
          ),
        ],
      );
    }
    final session = _currentHistorySession;
    final series = session != null && _historySession == session
        ? metricSeries
        : null;
    final points = series?.points ?? const <StorageMetricPoint>[];
    final usablePoints = points
        .where((point) => point.usageFraction != null)
        .toList(growable: false);
    final partialPoints = points.length - usablePoints.length;
    final tableScope = (
      changes: widget.controller,
      isCurrent: () =>
          mounted &&
          session != null &&
          _currentHistorySession == session &&
          _historySession == session &&
          identical(metricSeries, series),
    );
    final usageHistory = usablePoints
        .map((point) => point.usageFraction!)
        .toList(growable: false);
    final usedHistory = usablePoints
        .map((point) => point.usedBytes!)
        .toList(growable: false);
    final storageSummary = usablePoints.isEmpty
        ? ''
        : 'Latest ${formatPercent(usablePoints.last.usageFraction)} • '
              '${formatBytes(usablePoints.last.usedBytes)} / '
              '${formatBytes(usablePoints.last.totalBytes)}';
    final storageRange = usablePoints.isEmpty
        ? ''
        : 'Usage range '
              '${formatPercent(usageHistory.reduce((a, b) => a < b ? a : b))}–'
              '${formatPercent(usageHistory.reduce((a, b) => a > b ? a : b))} • '
              'Used range '
              '${formatBytes(usedHistory.reduce((a, b) => a < b ? a : b))}–'
              '${formatBytes(usedHistory.reduce((a, b) => a > b ? a : b))}';
    return _tabList(
      key: const Key('storage-capacity-list'),
      children: [
        WorkspaceIntro(
          icon: Icons.show_chart_rounded,
          eyebrow: 'STORAGE / READ ONLY',
          title: 'Capacity history',
          description:
              '${storage.id} on ${storage.node}\n'
              'Load history to read Proxmox averages. Results are not cached.',
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final timeframe in StorageMetricTimeframe.values)
              ChoiceChip(
                label: Text(timeframe.label),
                selected: metricTimeframe == timeframe,
                onSelected: loadingMetrics
                    ? null
                    : (_) => selectMetricTimeframe(timeframe),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: loadingMetrics || session == null ? null : loadMetrics,
            icon: loadingMetrics
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.show_chart_rounded),
            label: Text(
              loadingMetrics
                  ? 'Loading history…'
                  : series == null
                  ? 'Load history'
                  : 'Refresh history',
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          key: const Key('storage-history-snapshot'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: _capacitySnapshot(storage),
          ),
        ),
        if (session == null)
          const Text('Reconnect or refresh the overview to load history.'),
        if (session != null &&
            _historySession == session &&
            metricError != null) ...[
          const SizedBox(height: 10),
          Text(
            metricError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (series != null) ...[
          const SizedBox(height: 10),
          MessageCard(
            key: const Key('storage-history-coverage'),
            title: '${metricTimeframe.label} history',
            text: [
              '${usablePoints.length} of ${points.length} retained samples plotted',
              if (partialPoints > 0)
                '$partialPoints without a usable capacity ratio',
              if (series.malformedRecords > 0)
                '${series.malformedRecords} malformed ignored',
              if (series.truncated) 'Response truncated locally',
              if (_historyLoadedAt != null)
                'Loaded ${formatAge(_historyLoadedAt!)}',
            ].join('\n'),
            icon: Icons.query_stats_outlined,
            tone:
                partialPoints > 0 ||
                    series.malformedRecords > 0 ||
                    series.truncated
                ? MessageTone.warning
                : MessageTone.neutral,
          ),
          const SizedBox(height: 8),
          SparklineCard(
            title: 'Storage usage',
            icon: Icons.data_usage_rounded,
            values: usageHistory,
            timestamps: usablePoints.map((point) => point.timestamp).toList(),
            summary: storageSummary,
            secondaryText: storageRange,
            axisLabel: 'Storage usage (%)',
            timeframeLabel: metricTimeframe.label,
            tableScope: tableScope,
          ),
          const SizedBox(height: 8),
          StorageHistoryReviewCard(
            series: series,
            timeframe: metricTimeframe,
            now: DateTime.now(),
            currentStorage: storage,
            isTrusted:
                widget.controller.isInventoryFresh &&
                widget.controller.inventoryWarning == null &&
                widget.controller.storageMessage == null &&
                !widget.controller.refreshing &&
                storage.active == true &&
                storage.enabled != false,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      if (!_currentSession) {
        return Scaffold(
          appBar: AppBar(title: const Text('Storage unavailable')),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Connection changed. Reopen storage details from the active '
                'connection.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        );
      }

      final storage = currentStorage();
      final scheme = Theme.of(context).colorScheme;
      return InfrastructureDetailFrame(
        title: storage?.id ?? widget.storage.id,
        kind: 'storage',
        sections: const [
          (Key('storage-overview-tab'), 'Overview'),
          (Key('storage-capacity-tab'), 'Capacity'),
        ],
        refresh: widget.controller.refresh,
        pages: [_overviewTab(storage, scheme), _capacityTab(storage)],
      );
    },
  );
}

class _InfoLabel extends StatelessWidget {
  const _InfoLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Icon(icon, size: 16, color: Theme.of(context).colorScheme.secondary),
      Text(label, style: Theme.of(context).textTheme.labelMedium),
    ],
  );
}
