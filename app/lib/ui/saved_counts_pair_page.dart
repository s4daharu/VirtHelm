import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/offline_overview.dart';
import 'app_lock_screen.dart';
import 'operation_review_dialog.dart';
import 'settings_ledger.dart';

Future<void> showSavedCountsPair(
  BuildContext context,
  AppController controller,
  ConnectionProfile selected,
) async {
  final lock = AppLockScope.maybeOf(context);
  if (lock == null ||
      !lock.accessible ||
      ModalRoute.of(context)?.isCurrent != true) {
    return;
  }
  final review = controller.beginSavedCountsPair(selected);
  await Navigator.of(context).push<void>(
    _PairRoute(
      builder: (_) => Scaffold(
        body: Center(
          child: _PairSheet(controller: controller, lock: lock, review: review),
        ),
      ),
    ),
  );
}

// Cover removes permission even if it happens before the sheet is built.
class _PairRoute extends MaterialPageRoute<void> {
  _PairRoute({required super.builder});
  bool covered = false;
  VoidCallback? retire;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) {
      covered = true;
      retire?.call();
    }
    super.didChangeNext(nextRoute);
  }
}

class _PairSheet extends StatefulWidget {
  const _PairSheet({
    required this.controller,
    required this.lock,
    required this.review,
  });
  final AppController controller;
  final AppLockController lock;
  final SavedCountsPairReview? review;
  @override
  State<_PairSheet> createState() => _PairSheetState();
}

class _PairSheetState extends State<_PairSheet> with WidgetsBindingObserver {
  _PairRoute? _route;
  ({OfflineOverview active, OfflineOverview selected})? _samples;
  Timer? _deadline, _wallCheck;
  bool _closed = false, _reading = false;
  bool get _visible {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        !_closed &&
        _route?.isCurrent == true &&
        _route?.covered == false &&
        widget.lock.accessible &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  bool get _current {
    final review = widget.review;
    return _visible &&
        (review == null || widget.controller.savedCountsPairCurrent(review));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_check);
    widget.controller.repository.savedOfflineCountsChanges.addListener(_check);
    widget.lock.addListener(_check);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route == null && route is _PairRoute) {
      _route = route;
      route.retire = _retire;
      if (widget.review != null) {
        _wallCheck = Timer.periodic(
          const Duration(seconds: 1),
          (_) => _check(),
        );
      }
    }
    if (!identical(route, _route) ||
        !identical(AppLockScope.maybeOf(context), widget.lock)) {
      _clear();
    }
  }

  void _clear() {
    _closed = true;
    _reading = false;
    _samples = null;
    _deadline?.cancel();
    _wallCheck?.cancel();
  }

  void _retire() {
    if (_closed) return;
    _clear();
    if (mounted) setState(() {});
  }

  void _check() {
    if (!_current) _retire();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retire();
  }

  @override
  void dispose() {
    _clear();
    _route?.retire = null;
    widget.lock.removeListener(_check);
    widget.controller.removeListener(_check);
    widget.controller.repository.savedOfflineCountsChanges.removeListener(
      _check,
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _approve() async {
    final review = widget.review;
    if (review == null || _reading || _samples != null || !_current) return;
    setState(() => _reading = true);
    try {
      final samples = await widget.controller
          .readSavedCountsPair(review, routeCurrent: () => _visible)
          .timeout(const Duration(seconds: 5), onTimeout: () => null);
      if (samples == null || !_current) {
        _retire();
        return;
      }
      final first =
          samples.active.fetchedAt.isBefore(samples.selected.fetchedAt)
          ? samples.active.fetchedAt
          : samples.selected.fetchedAt;
      final remaining = first
          .add(OfflineOverview.maxAge)
          .difference(widget.controller.savedCountsPreviewTime);
      if (remaining <= Duration.zero) {
        _retire();
        return;
      }
      setState(() {
        _reading = false;
        _samples = samples;
      });
      _deadline = Timer(remaining, _retire);
    } on Object {
      _retire();
    }
  }

  String _date(DateTime value) =>
      "${value.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC";
  Widget _source(String role, String name, DateTime? timestamp) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(role, style: Theme.of(context).textTheme.labelMedium),
        Text(name, style: Theme.of(context).textTheme.titleSmall),
        if (timestamp != null) Text(_date(timestamp)),
      ],
    ),
  );
  Widget _metric(String title, int active, int selected) => SettingsRule(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Semantics(
        container: true,
        excludeSemantics: true,
        label: '$title. Active: $active. Selected: $selected.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Wrap(
              spacing: 20,
              runSpacing: 4,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [const Text('Active'), Text('$active')],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [const Text('Selected'), Text('$selected')],
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final close = TextButton(
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('Close'),
    );
    final review = widget.review;
    if (!_current) {
      return OperationReviewDialog(
        title: 'Comparison closed',
        actions: [close],
        children: const [
          Text('Open a new comparison from Manage connections.'),
        ],
      );
    }
    final samples = _samples;
    return OperationReviewDialog(
      title: samples == null
          ? 'Compare saved counts'
          : 'Saved counts comparison',
      actions: [
        close,
        if (review != null && samples == null)
          FilledButton(
            onPressed: _reading ? null : _approve,
            child: Text(_reading ? 'Checking…' : 'Show both observations'),
          ),
      ],
      children: review == null
          ? const [
              Text(
                'Two eligible, unambiguous observations are needed. Both connections must have counts saved during this app session. This view supports up to 128 saved connections.',
              ),
            ]
          : [
              if (samples == null)
                const Text(
                  'Show only the counts saved on this device for these two connections. This does not connect or switch connections.',
                )
              else
                const Text(
                  'Not live. Each observation includes only the resources visible to that connection at its own time. Connections can overlap and may have different permissions.',
                ),
              _source(
                'Active connection',
                review.active.name,
                samples?.active.fetchedAt,
              ),
              _source(
                'Selected connection',
                review.selected.name,
                samples?.selected.fetchedAt,
              ),
              if (samples != null) ...[
                _metric(
                  'Visible nodes',
                  samples.active.totalNodes,
                  samples.selected.totalNodes,
                ),
                _metric(
                  'Nodes shown online',
                  samples.active.onlineNodes,
                  samples.selected.onlineNodes,
                ),
                _metric(
                  'Visible workloads',
                  samples.active.totalGuests,
                  samples.selected.totalGuests,
                ),
                _metric(
                  'Workloads shown running',
                  samples.active.runningGuests,
                  samples.selected.runningGuests,
                ),
                _metric(
                  'Workloads shown stopped',
                  samples.active.stoppedGuests,
                  samples.selected.stoppedGuests,
                ),
              ],
            ],
    );
  }
}
