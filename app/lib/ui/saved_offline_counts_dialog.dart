import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/offline_overview.dart';
import 'app_lock_screen.dart';
import 'operation_review_dialog.dart';

Future<void> showSavedOfflineCountsReview(
  BuildContext context,
  AppController controller,
  ConnectionProfile profile,
) async {
  final owner = ModalRoute.of(context);
  final lock = AppLockScope.maybeOf(context);
  if (owner == null || !owner.isCurrent || lock?.accessible != true) return;
  final review = controller.beginInactiveSavedCountsReview(profile);
  await Navigator.of(context).push<void>(
    _SavedCountsRoute(
      builder: (_) => Scaffold(
        body: Center(
          child: _SavedCountsDialog(
            controller: controller,
            lock: lock!,
            review: review,
            alias: profile.name,
          ),
        ),
      ),
    ),
  );
}

class _SavedCountsRoute extends MaterialPageRoute<void> {
  _SavedCountsRoute({required super.builder});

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

class _SavedCountsDialog extends StatefulWidget {
  const _SavedCountsDialog({
    required this.controller,
    required this.lock,
    required this.review,
    required this.alias,
  });

  final AppController controller;
  final AppLockController lock;
  final InactiveSavedCountsReview? review;
  final String alias;

  @override
  State<_SavedCountsDialog> createState() => _SavedCountsDialogState();
}

class _SavedCountsDialogState extends State<_SavedCountsDialog>
    with WidgetsBindingObserver {
  _SavedCountsRoute? _route;
  OfflineOverview? _sample;
  DateTime? _lastWallTime;
  Timer? _expiry, _wallCheck;
  bool _retired = false, _loading = false;

  bool get _routeCurrent {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        !_retired &&
        _route?.isCurrent == true &&
        _route?.covered == false &&
        widget.lock.accessible &&
        (state == null || state == AppLifecycleState.resumed);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.lock.addListener(_validate);
    widget.controller.addListener(_validate);
    widget.controller.repository.savedOfflineCountsChanges.addListener(
      _validate,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ModalRoute.of(context);
    if (_route == null && next is _SavedCountsRoute) {
      _route = next;
      next.retire = _retire;
    }
    if (!identical(next, _route) ||
        !identical(AppLockScope.maybeOf(context), widget.lock)) {
      _retired = true;
      _sample = null;
      _expiry?.cancel();
      _wallCheck?.cancel();
    }
  }

  void _validate() {
    final review = widget.review;
    final wallNow = widget.controller.savedCountsPreviewTime;
    if (!_routeCurrent ||
        (review != null &&
            !widget.controller.inactiveSavedCountsReviewCurrent(review)) ||
        (_lastWallTime?.isAfter(wallNow) ?? false)) {
      _retire();
    } else if (_sample != null) {
      _lastWallTime = wallNow;
    }
  }

  void _retire() {
    if (_retired) return;
    _retired = true;
    _sample = null;
    _loading = false;
    _lastWallTime = null;
    _expiry?.cancel();
    _wallCheck?.cancel();
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retire();
  }

  @override
  void dispose() {
    _retired = true;
    _sample = null;
    _expiry?.cancel();
    _wallCheck?.cancel();
    _route?.retire = null;
    WidgetsBinding.instance.removeObserver(this);
    widget.lock.removeListener(_validate);
    widget.controller.removeListener(_validate);
    widget.controller.repository.savedOfflineCountsChanges.removeListener(
      _validate,
    );
    super.dispose();
  }

  Future<void> _approve() async {
    final review = widget.review;
    if (review == null || !_routeCurrent || _loading || _sample != null) return;
    setState(() => _loading = true);
    OfflineOverview? counts;
    try {
      counts = await widget.controller
          .readInactiveSavedCounts(review, routeCurrent: () => _routeCurrent)
          .timeout(const Duration(seconds: 5), onTimeout: () => null);
    } on Object {
      _retire();
      return;
    }
    if (!_routeCurrent ||
        counts == null ||
        !widget.controller.inactiveSavedCountsReviewCurrent(review)) {
      _retire();
      return;
    }
    final now = widget.controller.savedCountsPreviewTime;
    final remaining = counts.fetchedAt
        .add(OfflineOverview.maxAge)
        .difference(now);
    if (remaining <= Duration.zero || now.isBefore(counts.fetchedAt)) {
      _retire();
      return;
    }
    setState(() {
      _loading = false;
      _sample = counts;
      _lastWallTime = now;
    });
    // A monotonic timer prevents a backwards wall step extending this view.
    // Periodic validation also catches wall-clock jumps and exact cache scope.
    _expiry = Timer(remaining, _retire);
    _wallCheck = Timer.periodic(const Duration(seconds: 1), (_) => _validate());
  }

  String _formatTimestamp(BuildContext context, DateTime value) {
    final localizations = MaterialLocalizations.of(context);
    final utc = value.toUtc();
    final date = localizations.formatMediumDate(utc);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(utc));
    return 'Saved observation: $date • $time UTC';
  }

  Widget _metric(String label, int count) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Semantics(
      label: '$label: $count',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(label), Text('$count')],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    void close() => Navigator.of(context).pop();
    final closeButton = TextButton(
      onPressed: close,
      child: const Text('Close'),
    );
    final sample = _sample;
    final review = widget.review;
    if (_retired ||
        _route?.covered == true ||
        !widget.lock.accessible ||
        (review != null &&
            !widget.controller.inactiveSavedCountsReviewCurrent(review))) {
      return OperationReviewDialog(
        title: 'Preview closed',
        actions: [closeButton],
        children: const [Text('Open a new review from Manage connections.')],
      );
    }
    return OperationReviewDialog(
      title: sample == null ? 'Preview saved counts' : 'Saved counts',
      actions: [
        closeButton,
        if (sample == null && review != null)
          FilledButton(
            onPressed: _loading ? null : _approve,
            child: Text(
              _loading ? 'Checking saved counts…' : 'Show saved counts',
            ),
          ),
      ],
      children: [
        Text(widget.alias),
        if (sample == null && review == null)
          const Text(
            'No counts were confirmed for this connection during this app session. '
            'A successful refresh can save counts if offline counts are enabled.',
          )
        else if (sample == null)
          const Text(
            'This opens only the counts saved on this device for the selected connection. '
            'It does not connect or switch connections.',
          )
        else ...[
          const Text(
            'Not live. These counts include only resources visible to the saved connection at that time.',
          ),
          const SizedBox(height: 8),
          Text(_formatTimestamp(context, sample.fetchedAt)),
          _metric('Visible nodes', sample.totalNodes),
          _metric('Nodes shown online', sample.onlineNodes),
          _metric('Visible workloads', sample.totalGuests),
          _metric('Workloads shown running', sample.runningGuests),
          _metric('Workloads shown stopped', sample.stoppedGuests),
        ],
      ],
    );
  }
}
