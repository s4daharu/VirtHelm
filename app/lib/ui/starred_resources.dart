import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/starred_resources.dart';
import 'app_lock_screen.dart';
import 'foreground_route_observer.dart';
import 'resource_navigation.dart';
import 'theme.dart';

class StarredResourcesEntry extends StatefulWidget {
  const StarredResourcesEntry({
    super.key,
    required this.controller,
    required this.ownsHome,
  });
  final AppController controller;
  final bool Function() ownsHome;

  @override
  State<StarredResourcesEntry> createState() => _EntryState();
}

class _EntryState extends State<StarredResourcesEntry> {
  _StarsRoute? _route;
  AppLockController? _lock;
  Object _epoch = Object();

  void _retire() {
    _epoch = Object();
    _route?.retire();
  }

  void _access() {
    if (_lock?.accessible == false) _retire();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lock = AppLockScope.maybeOf(context);
    if (!identical(_lock, lock)) {
      _retire();
      _lock?.removeListener(_access);
      _lock = lock;
      lock?.addListener(_access);
    }
  }

  @override
  void didUpdateWidget(StarredResourcesEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller) ||
        !oldWidget.ownsHome()) {
      _retire();
    }
  }

  @override
  void dispose() {
    _retire();
    _lock?.removeListener(_access);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.controller,
        owner = widget.ownsHome,
        epoch = _epoch,
        lock = _lock;
    final scope = app.recentResourceScope, inv = app.inventory;
    if (scope == null || inv == null || !owner()) {
      return const SizedBox.shrink();
    }
    final nodes = app.favoriteNodes, guests = app.favoriteGuests;
    final origin = ModalRoute.of(context);
    final stamp = ForegroundRouteObserver.stampFor(origin);
    if (origin == null || stamp == null) return const SizedBox.shrink();
    bool current() =>
        mounted &&
        owner() &&
        origin.isActive &&
        identical(ForegroundRouteObserver.stampFor(origin), stamp) &&
        identical(epoch, _epoch) &&
        identical(app, widget.controller) &&
        identical(lock, _lock) &&
        lock?.accessible != false &&
        identical(nodes, app.favoriteNodes) &&
        identical(guests, app.favoriteGuests) &&
        app.guestPlacementRemaining(scope, inv) != null;
    Widget button(Object captured) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: OutlinedButton.icon(
        key: const Key('home-stars'),
        icon: const Icon(Icons.star_outline_rounded),
        label: const Text('Starred resources'),
        onPressed: () async {
          if (!current() ||
              !identical(captured, stamp.value) ||
              !origin.isCurrent ||
              _route != null) {
            return;
          }
          final report = StarredResources.from(inv, nodes, guests);
          final remaining = app.guestPlacementRemaining(scope, inv);
          if (remaining == null) return;
          if (report == null) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Starred resources could not be confirmed from this observation.',
                ),
              ),
            );
            return;
          }
          final route = _StarsRoute(
            app,
            lock,
            current,
            report,
            remaining,
            () => stamp.value,
          );
          _route = route;
          final target = await Navigator.of(context).push<Object>(route);
          if (!mounted || !identical(route, _route)) return;
          _route = null;
          if (target == null ||
              !identical(target, route.selected) ||
              !identical(stamp.value, route.returnExposure) ||
              !route.valid ||
              !current() ||
              !origin.isCurrent ||
              !identical(lock, AppLockScope.maybeOf(this.context)) ||
              !report.rows.any((row) => identical(row, target))) {
            return;
          }
          openCurrentResource(
            this.context,
            app,
            profileId: scope.session.connection.profileId,
            generation: scope.session.connection.generation,
            inventory: inv,
            storageRows: const [],
            target: target,
            destinationRoute: (page) => _StarDestinationRoute(
              (destination) =>
                  current() &&
                  identical(AppLockScope.maybeOf(destination), lock) &&
                  app.containsCurrentResource(target),
              page,
            ),
          );
        },
      ),
    );
    return ValueListenableBuilder(
      valueListenable: stamp,
      builder: (_, exposure, _) => button(exposure),
    );
  }
}

class _StarsRoute extends MaterialPageRoute<Object> {
  _StarsRoute(
    this.app,
    this.lock,
    this.source,
    this.report,
    Duration remaining,
    this.originExposure,
  ) : super(builder: (_) => const _StarsPage()) {
    timer = Timer(remaining, retire);
    app.addListener(_check);
    lock?.addListener(_check);
  }
  final AppController app;
  final AppLockController? lock;
  final bool Function() source;
  final StarredResources report;
  final Object Function() originExposure;
  Object? selected, returnExposure;
  late final Timer timer;
  final changed = ValueNotifier(false);
  bool retired = false, closed = false;

  bool get valid {
    if (!closed && !retired && !source()) retire();
    return !closed && !retired;
  }

  void _check() {
    if (!valid) retire();
  }

  void retire() {
    if (closed || retired) return;
    retired = true;
    scheduleMicrotask(() {
      if (!closed) changed.value = true;
    });
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) retire();
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    closed = true;
    timer.cancel();
    app.removeListener(_check);
    lock?.removeListener(_check);
    changed.dispose();
    super.dispose();
  }
}

class _StarsPage extends StatelessWidget {
  const _StarsPage();
  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as _StarsRoute;
    if (!identical(AppLockScope.maybeOf(context), route.lock)) route.retire();
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.4 + 12)
            .clamp(56.0, 112.0),
        title: const Text('Starred resources', maxLines: 2),
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: route.changed,
          builder: (context, _) {
            if (!route.valid || !route.isCurrent) {
              return const EmptyState(
                icon: Icons.link_off_rounded,
                title: 'Starred resources expired',
                body: 'Go back to Home to open the current observation.',
              );
            }
            final report = route.report, count = report.unavailable;
            return ListView.builder(
              key: const Key('stars-list'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: report.rows.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'This connection',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const Text(
                          'Choose a starred node or workload to open its details.',
                        ),
                        if (report.rows.isEmpty)
                          Text(
                            count == 0
                                ? 'No stars saved for this connection.'
                                : 'No saved stars match this observation.',
                          ),
                        if (count != 0)
                          Text(
                            count == 1
                                ? '1 saved star is not available in this observation.'
                                : '$count saved stars are not available in this observation.',
                          ),
                      ],
                    ),
                  );
                }
                final row = report.rows[i - 1];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      alignment: AlignmentDirectional.centerStart,
                    ),
                    onPressed: () {
                      if (context.mounted &&
                          route.valid &&
                          route.isCurrent &&
                          identical(
                            AppLockScope.maybeOf(context),
                            route.lock,
                          ) &&
                          route.app.containsCurrentResource(row)) {
                        route.selected = row;
                        Navigator.of(context).pop<Object>(row);
                        // Navigator exposes Home synchronously on pop. A second
                        // cover/pop before the awaiting continuation revokes this handoff.
                        route.returnExposure = route.originExposure();
                      }
                    },
                    child: Text(StarredResources.label(row)),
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

/// Only the first build adopts the picker selection. Once adopted, the
/// ordinary resource page owns its normal connection and operation guards.
class _StarDestinationRoute extends MaterialPageRoute<void> {
  _StarDestinationRoute(bool Function(BuildContext) current, Widget page)
    : super(
        builder: (context) {
          final route = ModalRoute.of(context)! as _StarDestinationRoute;
          final admitted = route._adopted ??=
              route.isCurrent && !route._covered && current(context);
          if (admitted) return page;
          return Scaffold(
            appBar: AppBar(title: const Text('Starred resources')),
            body: const EmptyState(
              icon: Icons.link_off_rounded,
              title: 'Starred selection expired',
              body: 'Go back to Home to select a current resource.',
            ),
          );
        },
      );
  bool? _adopted;
  bool _covered = false;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (_adopted == null && nextRoute != null) _covered = true;
    super.didChangeNext(nextRoute);
  }
}
