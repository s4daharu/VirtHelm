import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/guest_placement.dart';
import '../core/models.dart';
import 'app_lock_screen.dart';
import 'theme.dart';

/// One route instance owns one immutable filtered selection. Cover, access loss
/// or origin replacement retires it even if reversed before the next frame.
final class GuestPlacementRoute extends MaterialPageRoute<Guest> {
  GuestPlacementRoute({
    required this.app,
    required this.lock,
    required this.sourceCurrent,
    required this.report,
    required this.inventory,
    required Duration remaining,
  }) : super(builder: (_) => const _GuestPlacementPage()) {
    _timer = Timer(remaining, retire);
    app.addListener(_check);
    lock?.addListener(_check);
  }

  final AppController app;
  final AppLockController? lock;
  final bool Function() sourceCurrent;
  final GuestPlacement report;
  final Inventory inventory;
  late final _items = <Object>[
    for (final group in report.groups) ...[group, ...group.rows],
  ];
  late final Timer _timer;
  final _changed = ValueNotifier(false);
  bool _retired = false;
  bool _disposed = false;

  bool get valid {
    if (!_disposed &&
        !_retired &&
        (!sourceCurrent() || lock?.accessible == false)) {
      retire();
    }
    return !_retired && !_disposed;
  }

  void _check() {
    if (!valid) retire();
  }

  void retire() {
    if (_retired || _disposed) return;
    _retired = true;
    // Source widgets can be replaced while Flutter is building.
    scheduleMicrotask(() {
      if (!_disposed) _changed.value = true;
    });
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) retire();
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer.cancel();
    app.removeListener(_check);
    lock?.removeListener(_check);
    _changed.dispose();
    super.dispose();
  }
}

class _GuestPlacementPage extends StatelessWidget {
  const _GuestPlacementPage();

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as GuestPlacementRoute;
    if (!identical(AppLockScope.maybeOf(context), route.lock)) route.retire();
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.4 + 12)
            .clamp(56.0, 112.0),
        title: const Text('Guest placement', maxLines: 2),
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: route._changed,
          builder: (context, _) {
            if (!route.valid || !route.isCurrent) {
              return const EmptyState(
                icon: Icons.link_off_rounded,
                title: 'Placement review expired',
                body: 'Go back to Guests and reopen the current filtered list.',
              );
            }
            final report = route.report;
            return ListView.builder(
              key: const Key('guest-placement-scroll'),
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
              itemCount: 1 + route._items.length,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        report.visibleCount == 1
                            ? '1 visible entry'
                            : '${report.visibleCount} visible entries',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        report.templateCount == 1
                            ? '1 template'
                            : '${report.templateCount} templates',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Inventory observed: ${route.inventory.fetchedAt.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Counts follow your Guests filters and include templates. This is reported placement, not health, HA status or migration history.',
                      ),
                      if (report.visibleCount == 0)
                        const Text('No entries match the current filters.'),
                      const SizedBox(height: 12),
                    ],
                  );
                }
                final item = route._items[i - 1];
                if (item is GuestPlacementGroup) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 14, bottom: 6),
                    child: Semantics(
                      header: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.node ?? 'Unconfirmed node',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            item.rows.length == 1
                                ? '1 matching entry'
                                : '${item.rows.length} matching entries',
                          ),
                          const Divider(),
                        ],
                      ),
                    ),
                  );
                }
                final row = item as GuestPlacementRow;
                final g = row.guest;
                final label =
                    '${g.name}\n${g.kind == 'qemu'
                        ? 'QEMU'
                        : g.kind == 'lxc'
                        ? 'LXC'
                        : 'Unknown type'} ${g.vmid}${g.isTemplate ? ' · Template' : ''}';
                final target = row.target;
                if (target == null) {
                  return Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      [
                        label,
                        if (Node.isExactTargetName(g.node) &&
                            g.node.toLowerCase() != 'unknown')
                          'Reported node: ${g.node}',
                        '${row.reason} · Details withheld',
                      ].join('\n'),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: OutlinedButton(
                    key: Key('placement-target-${g.kind}-${g.vmid}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      alignment: AlignmentDirectional.centerStart,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    onPressed: () {
                      if (context.mounted &&
                          route.valid &&
                          route.isCurrent &&
                          identical(
                            AppLockScope.maybeOf(context),
                            route.lock,
                          ) &&
                          route.app.containsCurrentResource(target)) {
                        Navigator.of(context).pop<Guest>(target);
                      }
                    },
                    child: Text(label),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
