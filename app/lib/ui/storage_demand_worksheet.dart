import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/storage_demand.dart';
import 'app_lock_screen.dart';
import 'foreground_route_observer.dart';

/// This entry is scoped to Storage > Overview and the immutable observation
/// used to render it; a newer inventory must paint a new callback.
class StorageDemandEntry extends StatefulWidget {
  const StorageDemandEntry({
    super.key,
    required this.app,
    required this.window,
    required this.inventory,
    required this.pool,
    required this.observation,
  });
  final AppController app;
  final StorageNodeComparisonScope window;
  final Inventory inventory;
  final StoragePool pool;
  final DemandObservation observation;

  @override
  State<StorageDemandEntry> createState() => _Entry();
}

class _Entry extends State<StorageDemandEntry> with WidgetsBindingObserver {
  AppLockController? _lock;
  TabController? _tabs;
  ValueListenable<Object>? _cover;
  _DemandRoute? _open;
  int _epoch = 0;

  void _invalidate() {
    _epoch++;
    _open?.retire();
  }

  void _checkTab() {
    if (_tabs?.index != 0) {
      _invalidate();
    } else if (mounted) {
      setState(() {});
    }
  }

  void _checkLock() {
    if (_lock?.accessible == false) _invalidate();
  }

  void _coverChanged() {
    // The stamp already invalidated callbacks synchronously. Only paint a new
    // callback outside the Navigator's stack-mutation/build phase.
    scheduleMicrotask(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _invalidate();
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.maybeOf(context),
        lock = AppLockScope.maybeOf(context);
    final cover = ForegroundRouteObserver.stampFor(ModalRoute.of(context));
    if (!identical(lock, _lock) ||
        !identical(tabs, _tabs) ||
        !identical(_cover, cover)) {
      _invalidate();
      _lock?.removeListener(_checkLock);
      _tabs?.removeListener(_checkTab);
      _cover?.removeListener(_coverChanged);
      _lock = lock;
      _tabs = tabs;
      _cover = cover;
      _lock?.addListener(_checkLock);
      _tabs?.addListener(_checkTab);
      _cover?.addListener(_coverChanged);
    }
  }

  @override
  void didUpdateWidget(StorageDemandEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.app, widget.app) ||
        !identical(oldWidget.pool, widget.pool) ||
        !identical(oldWidget.inventory, widget.inventory)) {
      _invalidate();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _invalidate();
    _tabs?.removeListener(_checkTab);
    _lock?.removeListener(_checkLock);
    _cover?.removeListener(_coverChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app,
        window = widget.window,
        inventory = widget.inventory,
        epoch = _epoch;
    final origin = ModalRoute.of(context);
    final cover = _cover, stamp = cover?.value;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    Duration? remaining() =>
        app.hasCurrentCapacityStorage &&
            app.inventoryWarning == null &&
            identical(app.inventory, inventory)
        ? app.storageComparisonRemaining(window)
        : null;
    return OutlinedButton.icon(
      key: const Key('storage-demand-entry'),
      icon: const Icon(Icons.calculate_outlined),
      label: const Text('Model storage demand'),
      onPressed:
          cover == null ||
              _lock?.accessible == false ||
              lifecycle != null && lifecycle != AppLifecycleState.resumed
          ? null
          : () async {
              if (!mounted ||
                  _epoch != epoch ||
                  _tabs?.index != 0 ||
                  _open != null ||
                  _lock?.accessible == false ||
                  origin?.isCurrent != true ||
                  !identical(cover, _cover) ||
                  !identical(cover, ForegroundRouteObserver.stampFor(origin)) ||
                  !identical(stamp, cover.value)) {
                return;
              }
              final ttl = remaining();
              if (ttl == null) return;
              final route = _DemandRoute(
                app,
                widget.observation,
                _lock,
                remaining,
                ttl,
              );
              _epoch++;
              _open = route;
              try {
                await origin!.navigator!.push<void>(route);
              } finally {
                if (mounted && identical(_open, route)) {
                  setState(() {
                    _open = null;
                  });
                }
              }
            },
    );
  }
}

final class _DemandRoute extends MaterialPageRoute<void> {
  _DemandRoute(
    this.app,
    this.observation,
    this.lock,
    this.remaining,
    Duration ttl,
  ) : super(builder: (_) => const _Worksheet()) {
    deadline = Timer(ttl, retire);
    app.addListener(_check);
    lock?.addListener(_check);
  }
  final AppController app;
  final DemandObservation observation;
  final AppLockController? lock;
  final Duration? Function() remaining;
  late final Timer deadline;
  final expired = ValueNotifier(false);
  bool retired = false, disposed = false;
  bool get current =>
      !retired && isCurrent && lock?.accessible != false && remaining() != null;
  void _check() {
    if (lock?.accessible == false || remaining() == null) retire();
  }

  void retire() {
    if (retired || disposed) return;
    retired = true;
    scheduleMicrotask(() {
      if (!disposed) expired.value = true;
    });
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) retire();
    super.didChangeNext(nextRoute);
  }

  @override
  bool didPop(void result) {
    final popped = super.didPop(result);
    if (popped) retire();
    return popped;
  }

  @override
  void dispose() {
    disposed = true;
    deadline.cancel();
    app.removeListener(_check);
    lock?.removeListener(_check);
    expired.dispose();
    super.dispose();
  }
}

class _Worksheet extends StatelessWidget {
  const _Worksheet();
  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as _DemandRoute;
    if (!identical(AppLockScope.maybeOf(context), route.lock)) route.retire();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Capacity worksheet', maxLines: 2),
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.5 + 12)
            .clamp(56.0, 118.0),
      ),
      body: SafeArea(
        child: ValueListenableBuilder<bool>(
          valueListenable: route.expired,
          builder: (_, _, _) => route.current
              ? _Form(route)
              : const Center(child: Text('Worksheet expired')),
        ),
      ),
    );
  }
}

class _Form extends StatefulWidget {
  const _Form(this.route);
  final _DemandRoute route;
  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  String _bytes(int bytes) =>
      bytes < 1024 ? '$bytes B' : '${formatBytes(bytes)} ($bytes B)';
  final parts = {
    for (final p in DemandPart.values)
      p: DemandLine(p, '0', '1', DemandUnit.mib),
  };
  String reserve = '0';
  DemandUnit reserveUnit = DemandUnit.mib;
  bool evaluated = false;
  DemandResult? answer;
  void _edit(VoidCallback change) {
    if (!mounted || !widget.route.current) return;
    setState(() {
      change();
      evaluated = false;
      answer = null;
    });
  }

  void _calculate() {
    if (!mounted || !widget.route.current) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      evaluated = true;
      answer = DemandResult.calculate(
        available: widget.route.observation.available,
        lines: parts.values.toList(),
        reserve: reserve,
        reserveUnit: reserveUnit,
      );
    });
  }

  Widget _number(
    String key,
    String label,
    String value,
    int digits,
    ValueChanged<String> changed,
  ) => TextFormField(
    key: Key(key),
    initialValue: value,
    keyboardType: TextInputType.number,
    enableSuggestions: false,
    autocorrect: false,
    enableInteractiveSelection: false,
    // Reject the whole oversized value instead of accidentally calculating
    // with a shortened prefix. Blank is not silently interpreted as zero.
    inputFormatters: [
      TextInputFormatter.withFunction(
        (_, next) => next.text.length <= digits ? next : TextEditingValue.empty,
      ),
    ],
    decoration: InputDecoration(
      label: Text(label),
      border: const OutlineInputBorder(),
    ),
    onChanged: (v) => _edit(() => changed(v)),
  );
  Widget _units(
    String label,
    DemandUnit selected,
    ValueChanged<DemandUnit> changed,
  ) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final u in DemandUnit.values)
        Semantics(
          label: '$label unit',
          child: ChoiceChip(
            label: Text(u.label),
            selected: u == selected,
            onSelected: (_) => _edit(() => changed(u)),
          ),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final obs = widget.route.observation,
        r = answer,
        theme = Theme.of(context).textTheme;
    return SingleChildScrollView(
      key: const Key('storage-demand-scroll'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${obs.pool} on ${obs.node}', style: theme.titleLarge),
          Text('Reported available: ${_bytes(obs.available)}'),
          Text(
            'Inventory timestamp (UTC): ${obs.inventoryAt.toIso8601String()}',
          ),
          const Text(
            'Model a hypothetical demand on this pool only. Enter whole numbers; a quantity of 0 excludes a component. The optional reserve is also hypothetical.',
          ),
          const Text(
            'This arithmetic does not check feasibility, predict future space, or reserve storage. No server action is performed.',
          ),
          for (final line in parts.values) ...[
            const Divider(height: 32),
            Text(line.part.label, style: theme.titleMedium),
            const SizedBox(height: 8),
            _number('${line.part.name}-count', 'Quantity', line.count, 6, (v) {
              final l = parts[line.part]!;
              parts[line.part] = DemandLine(l.part, v, l.size, l.unit);
            }),
            const SizedBox(height: 8),
            _number('${line.part.name}-size', 'Size per item', line.size, 12, (
              v,
            ) {
              final l = parts[line.part]!;
              parts[line.part] = DemandLine(l.part, l.count, v, l.unit);
            }),
            _units(line.part.label, line.unit, (u) {
              final l = parts[line.part]!;
              parts[line.part] = DemandLine(l.part, l.count, l.size, u);
            }),
          ],
          const Divider(height: 32),
          _number(
            'reserve-size',
            'Optional reserve',
            reserve,
            12,
            (v) => reserve = v,
          ),
          _units('Reserve', reserveUnit, (u) => reserveUnit = u),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('storage-demand-calculate'),
            onPressed: _calculate,
            child: const Text('Calculate'),
          ),
          if (evaluated)
            Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  if (r == null)
                    const Text(
                      'Enter whole numbers for every field: up to 6 digits for quantities and 12 for sizes. Total bytes must not exceed 9007199254740991.',
                    )
                  else ...[
                    Text('Component demand: ${_bytes(r.demand)}'),
                    Text('Hypothetical reserve: ${_bytes(r.reserve)}'),
                    Text(
                      'Total requested including reserve: ${_bytes(r.total)}',
                    ),
                    Text(
                      r.balance == 0
                          ? 'Exact match: 0 B difference'
                          : r.balance > 0
                          ? 'Surplus: ${_bytes(r.balance)}'
                          : 'Shortfall: ${_bytes(-r.balance)}',
                      style: theme.titleMedium,
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
