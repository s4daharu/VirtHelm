import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/profile_repository.dart';
import 'app_lock_screen.dart';
import 'operation_review_dialog.dart';

/// ModalRoute.isCurrent alone would allow a queued approval to revive after
/// a second dialog was opened and dismissed before a preference write began.
class _CacheReviewRoute extends DialogRoute<void> {
  _CacheReviewRoute({required super.context, required super.builder});
  bool wasCovered = false;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) wasCovered = true;
    super.didChangeNext(nextRoute);
  }
}

Future<void> showOfflineCacheClearReview(
  BuildContext context,
  AppController controller,
  ConnectionProfile profile,
) async {
  final review = controller.reviewOfflineCacheClear(profile);
  final owner = ModalRoute.of(context);
  if (review == null || owner == null || !owner.isCurrent) return;
  await Navigator.of(context).push<void>(
    _CacheReviewRoute(
      context: context,
      builder: (_) => _CacheReview(
        controller: controller,
        review: review,
        profile: profile,
        ownerActive: () => context.mounted && owner.isActive,
      ),
    ),
  );
}

class _CacheReview extends StatefulWidget {
  const _CacheReview({
    required this.controller,
    required this.review,
    required this.profile,
    required this.ownerActive,
  });
  final bool Function() ownerActive;
  final AppController controller;
  final OfflineCacheClearReview review;
  final ConnectionProfile profile;
  @override
  State<_CacheReview> createState() => _CacheReviewState();
}

class _CacheReviewState extends State<_CacheReview>
    with WidgetsBindingObserver {
  AppLockController? _lock;
  _CacheReviewRoute? _route;
  bool _retired = false, _working = false;
  OfflineCacheClearResult? _result;

  bool get _routeCurrent {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        !_retired &&
        widget.ownerActive() &&
        _route?.isCurrent == true &&
        _route?.wasCovered == false &&
        (_lock?.accessible ?? true) &&
        (state == null || state == AppLifecycleState.resumed);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final lock = AppLockScope.maybeOf(context);
    if (_route != null &&
        (!identical(_route, route) || !identical(_lock, lock))) {
      _retired = true;
    }
    _route = route is _CacheReviewRoute ? route : null;
    if (!identical(_lock, lock)) {
      _lock?.removeListener(_lockChanged);
      _lock = lock;
      _lock?.addListener(_lockChanged);
    }
  }

  void _lockChanged() {
    if (_lock?.accessible == false) _retire();
  }

  void _retire() {
    if (!_retired && mounted) setState(() => _retired = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retire();
  }

  @override
  void dispose() {
    _retired = true;
    WidgetsBinding.instance.removeObserver(this);
    _lock?.removeListener(_lockChanged);
    super.dispose();
  }

  void _close() {
    if (_route?.isCurrent == true) Navigator.of(context).pop();
  }

  Future<void> _confirm() async {
    if (_working || _result != null || !_routeCurrent) return;
    setState(() => _working = true);
    OfflineCacheClearResult result;
    try {
      result = await widget.controller.clearReviewedOfflineCaches(
        widget.review,
        routeCurrent: () => _routeCurrent,
      );
    } catch (_) {
      result = OfflineCacheClearResult.unconfirmed;
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final result = _result;
      final current = widget.controller.reviewOfflineCacheClear(widget.profile);
      final reviewed = widget.review;
      // Our own commit changes only the cache revision; still suppress detail
      // on an unrelated profile switch, changed configuration, or interruption.
      final sameTarget =
          current != null &&
          identical(current.configuration, reviewed.configuration) &&
          current.foregroundEpoch == reviewed.foregroundEpoch &&
          current.generation == reviewed.generation;
      if (!_routeCurrent ||
          !sameTarget ||
          result == OfflineCacheClearResult.expired ||
          (!_working && result == null && current != reviewed)) {
        return OperationReviewDialog(
          title: 'Review closed',
          actions: [TextButton(onPressed: _close, child: const Text('Close'))],
          children: const [
            Text('Reopen this connection to review its offline data.'),
          ],
        );
      }
      if (result != null) {
        final cleared = result == OfflineCacheClearResult.cleared;
        return OperationReviewDialog(
          title: cleared ? 'Offline data cleared' : 'Could not confirm removal',
          actions: [FilledButton(onPressed: _close, child: const Text('Done'))],
          children: [
            Text(
              cleared
                  ? 'The offline overview and guest list were cleared from this device.'
                  : 'The device did not confirm both removals. Some cached data may remain on disk.',
            ),
          ],
        );
      }
      return OperationReviewDialog(
        title: 'Clear offline data?',
        actions: [
          TextButton(
            onPressed: _working ? null : _close,
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-clear-offline'),
            onPressed: _working ? null : _confirm,
            child: Text(_working ? 'Clearing…' : 'Clear data'),
          ),
        ],
        children: [
          Text(reviewed.name, style: Theme.of(context).textTheme.titleSmall),
          Text(reviewed.endpoint),
          const SizedBox(height: 8),
          const Text(
            'Remove only this connection’s cached overview and guest list from this device. Your token, connection and offline settings stay unchanged. An enabled cache can refill after a new successful refresh.',
          ),
        ],
      );
    },
  );
}
