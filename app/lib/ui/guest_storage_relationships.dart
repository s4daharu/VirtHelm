import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/guest_storage_references.dart';
import '../core/models.dart';
import 'app_lock_screen.dart';
import 'foreground_route_observer.dart';

typedef AcceptedGuestConfig = ({
  GuestConfigObservation scope,
  GuestStorageReferences references,
  int sequence,
});

final _version = RegExp(r'^(?:8\.4|9\.2)(?:\.[0-9]+)?(?:-[0-9]+)?$');

final class _Review {
  const _Review(this.app, this.config, this.storage, this.slots);
  final AppController app;
  final AcceptedGuestConfig config;
  final StorageNodeComparisonScope storage;
  final List<GuestStorageSlot> slots;

  static _Review? capture(AppController app, AcceptedGuestConfig? config) {
    if (config == null ||
        !app.hasCurrentCapacityStorage ||
        !_version.hasMatch(app.active?.lastServerVersion ?? '')) {
      return null;
    }
    final scope = config.scope,
        guest = scope.guest,
        inventory = scope.observation;
    final refs = config.references;
    if (refs.kind != guest.kind ||
        !identical(inventory, app.inventory) ||
        !inventory.haLocationIdentitiesConsistent ||
        inventory.nodes.length > 256 ||
        app.storages.length > 4096 ||
        !Node.isExactTargetName(guest.node)) {
      return null;
    }
    final normalized = <String>{}, onNode = <String, StoragePool>{};
    for (final row in inventory.nodes) {
      if (!Node.isExactTargetName(row.name) ||
          !normalized.add(row.name.toLowerCase())) {
        return null;
      }
    }
    if (!inventory.nodes.any((n) => n.name == guest.node)) return null;
    final folded = <String>{};
    for (final row in app.storages) {
      if (row.node.trim().toLowerCase() != guest.node.toLowerCase()) continue;
      if (row.node != guest.node ||
          !GuestStorageReferences.isExactPoolId(row.id) ||
          !folded.add(row.id.toLowerCase())) {
        return null;
      }
      onNode[row.id] = row;
    }
    if (!refs.slots.every((s) => onNode.containsKey(s.pool))) return null;
    final storage = app.storageNodeComparisonScope(
      profileId: scope.session.profileId,
      generation: scope.session.generation,
      anchor: onNode[refs.slots.first.pool]!,
    );
    if (storage == null ||
        storage.report.partial ||
        storage.storageCoverage != null ||
        storage.inventoryLimited ||
        app.storageComparisonRemaining(storage) == null) {
      return null;
    }
    return _Review(app, config, storage, refs.slots);
  }
}

/// The ordinary configuration read owns its own transient result. Only a
/// successful operator-initiated read within this exact tab activation may
/// additionally produce a relationship review. Returning to a tab or page
/// never reinterprets an earlier configuration as a new read.
class GuestStorageConfigurationControls extends StatefulWidget {
  const GuestStorageConfigurationControls({
    super.key,
    required this.app,
    required this.guest,
    required this.currentScope,
    required this.loading,
    required this.previouslyLoaded,
    required this.load,
    required this.accepted,
  });
  final AppController app;
  final Guest? guest;
  final bool loading, previouslyLoaded;
  final GuestConfigObservation? Function() currentScope;
  final Future<void> Function() load;
  final AcceptedGuestConfig? Function() accepted;
  @override
  State<GuestStorageConfigurationControls> createState() => _ControlsState();
}

class _ControlsState extends State<GuestStorageConfigurationControls>
    with WidgetsBindingObserver {
  _Review? _review;
  _ReviewRoute? _open;
  Timer? _deadline;
  TabController? _tabs;
  AppLockController? _lock;
  ModalRoute<dynamic>? _origin;
  ValueListenable<Object>? _cover;
  bool _openingOwnRoute = false;
  void _coverChanged() {
    if (!_openingOwnRoute) {
      _retire();
      _repaint();
    }
  }

  bool _sameCover(ValueListenable<Object>? stamp, Object? value) =>
      identical(_cover, stamp) &&
      identical(ForegroundRouteObserver.stampFor(_origin), stamp) &&
      identical(stamp?.value, value);
  int _epoch = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.app.addListener(_changed);
  }

  bool get _resumed =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  void _retire() {
    _epoch++;
    _deadline?.cancel();
    _deadline = null;
    _review = null;
    _open?.retire();
  }

  void _repaint() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _live(_Review r) =>
      identical(_review, r) &&
      _cover != null &&
      identical(ForegroundRouteObserver.stampFor(_origin), _cover) &&
      identical(widget.app, r.app) &&
      widget.accepted() == r.config &&
      widget.app.storageComparisonRemaining(r.storage) != null &&
      _tabs?.index == 2 &&
      _lock?.accessible != false &&
      _resumed;
  void _changed() {
    final r = _review;
    if (widget.app.refreshing ||
        _tabs?.index != 2 ||
        _lock?.accessible == false ||
        (r != null && !_live(r))) {
      _retire();
      _repaint();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _retire();
      _repaint();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final origin = ModalRoute.of(context);
    final cover = ForegroundRouteObserver.stampFor(origin);
    if (!identical(_origin, origin) || !identical(cover, _cover)) {
      _retire();
      _cover?.removeListener(_coverChanged);
      _origin = origin;
      _cover = cover;
      _cover?.addListener(_coverChanged);
    }
    final tabs = DefaultTabController.maybeOf(context),
        lock = AppLockScope.maybeOf(context);
    if (!identical(tabs, _tabs) || !identical(lock, _lock)) {
      _retire();
      _tabs?.removeListener(_changed);
      _lock?.removeListener(_changed);
      _tabs = tabs;
      _lock = lock;
      _tabs?.addListener(_changed);
      _lock?.addListener(_changed);
    }
    if (ModalRoute.isCurrentOf(context) != true && _open == null) _retire();
  }

  @override
  void didUpdateWidget(GuestStorageConfigurationControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.app, widget.app)) {
      oldWidget.app.removeListener(_changed);
      widget.app.addListener(_changed);
      _retire();
    }
    if (!identical(oldWidget.guest, widget.guest)) _retire();
    final r = _review;
    if (r != null && !_live(r)) _retire();
  }

  @override
  void dispose() {
    _retire();
    widget.app.removeListener(_changed);
    _cover?.removeListener(_coverChanged);
    _tabs?.removeListener(_changed);
    _lock?.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load(
    int renderedEpoch,
    GuestConfigObservation source,
    ValueListenable<Object>? stamp,
    Object? stampValue,
  ) async {
    if (!mounted ||
        _epoch != renderedEpoch ||
        widget.currentScope() != source ||
        !_resumed ||
        _lock?.accessible == false ||
        !_sameCover(stamp, stampValue) ||
        widget.loading ||
        _tabs?.index != 2 ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _retire();
    final epoch = _epoch,
        app = widget.app,
        guest = widget.guest,
        old = widget.accepted();
    await widget.load();
    if (!mounted ||
        _epoch != epoch ||
        stamp == null ||
        !_sameCover(stamp, stampValue) ||
        widget.currentScope() != source ||
        !identical(widget.app, app) ||
        !identical(widget.guest, guest) ||
        _tabs?.index != 2 ||
        !_resumed ||
        _lock?.accessible == false ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final receipt = widget.accepted();
    if (receipt == null || receipt == old || receipt.scope != source) return;
    final review = _Review.capture(app, receipt);
    if (review == null) return;
    final remaining = app.storageComparisonRemaining(review.storage);
    if (remaining == null) return;
    _deadline = Timer(remaining, () {
      _retire();
      _repaint();
    });
    setState(() => _review = review);
  }

  Future<void> _show(
    _Review r,
    int renderedEpoch,
    ValueListenable<Object>? stamp,
    Object? stampValue,
  ) async {
    if (!mounted ||
        !_live(r) ||
        _epoch != renderedEpoch ||
        stamp == null ||
        !_sameCover(stamp, stampValue) ||
        _open != null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final route = _ReviewRoute(r, () => mounted && _live(r), _lock, () {
      if (mounted && identical(_review, r)) {
        _retire();
        _repaint();
      }
    });
    _open = route;
    try {
      _openingOwnRoute = true;
      late final Future<void> completion;
      try {
        completion = Navigator.of(context).push<void>(route);
      } finally {
        _openingOwnRoute = false;
      }
      await completion;
    } finally {
      if (identical(_open, route)) _open = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _review;
    final source = widget.currentScope(),
        renderedEpoch = _epoch,
        stamp = _cover,
        stampValue = _cover?.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton.tonalIcon(
          key: const Key('guest-load-configuration'),
          onPressed:
              source != null &&
                  !widget.loading &&
                  _resumed &&
                  _lock?.accessible != false
              ? () => _load(renderedEpoch, source, stamp, stampValue)
              : null,
          icon: widget.loading
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.tune_rounded),
          label: Text(
            widget.loading
                ? 'Loading configuration…'
                : widget.previouslyLoaded
                ? 'Refresh configuration'
                : 'Load configuration',
          ),
        ),
        if (r != null && _live(r)) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('guest-storage-relationships-entry'),
            onPressed: () => _show(r, renderedEpoch, stamp, stampValue),
            icon: const Icon(Icons.storage_outlined),
            label: const Text('Review storage relationships'),
          ),
        ] else if (widget.previouslyLoaded && !widget.loading)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'No storage relationship review is available for this read. It needs supported volume references and a complete, matching storage list for this node.',
            ),
          ),
      ],
    );
  }
}

final class _ReviewRoute extends MaterialPageRoute<void> {
  _ReviewRoute(this.review, this.sourceCurrent, this.lock, this.onCover)
    : super(builder: (_) => const _ReviewPage());
  final _Review review;
  final bool Function() sourceCurrent;
  final VoidCallback onCover;
  final AppLockController? lock;
  final changed = ValueNotifier(false);
  bool retired = false, disposed = false;
  void retire() {
    if (retired || disposed) return;
    retired = true;
    scheduleMicrotask(() {
      if (!disposed) changed.value = true;
    });
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) {
      retire();
      onCover();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    disposed = true;
    changed.dispose();
    super.dispose();
  }
}

class _ReviewPage extends StatelessWidget {
  const _ReviewPage();
  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as _ReviewRoute;
    if (!identical(AppLockScope.maybeOf(context), route.lock) ||
        route.lock?.accessible == false) {
      route.retire();
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Storage relationships', maxLines: 2),
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.4 + 12)
            .clamp(56.0, 112.0),
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: Listenable.merge([route.changed, route.review.app]),
          builder: (context, _) {
            if (route.retired || !route.isCurrent || !route.sourceCurrent()) {
              return const Center(child: Text('Storage review expired'));
            }
            return ListView(
              padding: const EdgeInsets.all(16),
              key: const Key('guest-storage-relationships-report'),
              children: [
                Text(
                  'Configured storage references',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Each configuration slot names a storage ID also reported for this node. The configuration may include pending values. These separate reads do not establish ownership, running attachment, available capacity, or migration or restore eligibility.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'Unused references, optical media and bind/device paths are not shown.',
                ),
                for (final row in route.review.slots)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row.slot),
                    subtitle: Text(row.pool),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
