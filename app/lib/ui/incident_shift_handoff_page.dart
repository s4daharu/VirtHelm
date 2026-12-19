import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import 'app_lock_screen.dart';

class _HandoffLifecycle with WidgetsBindingObserver {
  _HandoffLifecycle(this.retire);
  final VoidCallback retire;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) retire();
  }
}

/// The reviewed string is immutable. The permission to display or copy it is
/// not: a lost source, even if restored, never makes this preview valid again.
final class IncidentShiftHandoffRoute extends MaterialPageRoute<void> {
  IncidentShiftHandoffRoute({
    required this.app,
    required this.lock,
    required this.sourceCurrent,
    required this.report,
    required this.prepared,
    required Duration maximumAge,
  }) : _lastWallTime = prepared,
       deadline = prepared.add(maximumAge),
       super(builder: (_) => const _Preview()) {
    app.addListener(_check);
    lock?.addListener(_check);
    _lifecycle = _HandoffLifecycle(retire);
    WidgetsBinding.instance.addObserver(_lifecycle);
    _timer = Timer(maximumAge, retire);
  }
  final AppController app;
  final AppLockController? lock;
  final bool Function(DateTime) sourceCurrent;
  final String report;
  final DateTime prepared, deadline;
  DateTime _lastWallTime;
  late final Timer _timer;
  late final _HandoffLifecycle _lifecycle;
  final changed = ValueNotifier(false);
  bool _retired = false, _disposed = false;

  bool get usable {
    if (_retired || _disposed) return false;
    final now = DateTime.now().toUtc();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (now.isBefore(_lastWallTime) ||
        !now.isBefore(deadline) ||
        lock?.accessible == false ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        !sourceCurrent(now)) {
      retire();
      return false;
    }
    _lastWallTime = now;
    return true;
  }

  void _check() {
    if (!usable) retire();
  }

  void retire() {
    if (_retired || _disposed) return;
    _retired = true;
    scheduleMicrotask(() {
      if (!_disposed) changed.value = true;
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
    WidgetsBinding.instance.removeObserver(_lifecycle);
    app.removeListener(_check);
    lock?.removeListener(_check);
    _timer.cancel();
    changed.dispose();
    super.dispose();
  }
}

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  String? feedback;
  bool copying = false;
  bool _current(IncidentShiftHandoffRoute route) =>
      mounted &&
      route.isCurrent &&
      identical(route.lock, AppLockScope.maybeOf(context)) &&
      route.usable;
  Future<void> _copy(IncidentShiftHandoffRoute route) async {
    if (copying || !_current(route)) return;
    setState(() {
      copying = true;
      feedback = null;
    });
    var ok = false;
    try {
      await Clipboard.setData(ClipboardData(text: route.report));
      ok = true;
    } on PlatformException {
      /* Never include raw platform errors. */
    } on MissingPluginException {
      /* No clipboard on this platform. */
    }
    if (!mounted) return;
    setState(() {
      copying = false;
      if (_current(route)) {
        feedback = ok ? 'Copied to clipboard.' : 'Clipboard copy failed.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as IncidentShiftHandoffRoute;
    if (!identical(AppLockScope.maybeOf(context), route.lock)) route.retire();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shift handoff', maxLines: 2),
        toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 2.4 + 12)
            .clamp(56.0, 112.0),
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: route.changed,
          builder: (_, _) {
            if (!_current(route)) {
              return ListView(
                padding: const EdgeInsets.all(18),
                children: const [
                  Text('Handoff expired'),
                  Text('Go back to History to prepare a new preview.'),
                ],
              );
            }
            return ListView(
              padding: const EdgeInsets.all(18),
              children: [
                Text(
                  'Review before copying',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'Only counts, filter categories, and times are included. Your device may retain clipboard text.',
                ),
                const SizedBox(height: 16),
                Text(route.report, key: const Key('history-shift-text')),
                const SizedBox(height: 16),
                FilledButton.tonal(
                  key: const Key('history-shift-copy'),
                  onPressed: copying ? null : () => _copy(route),
                  child: const Text('Copy handoff'),
                ),
                if (feedback != null)
                  Semantics(liveRegion: true, child: Text(feedback!)),
              ],
            );
          },
        ),
      ),
    );
  }
}
