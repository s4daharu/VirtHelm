import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/offline_overview.dart';
import '../core/profile_repository.dart';
import 'app_lock_screen.dart';
import 'settings_ledger.dart';

void openSiteOverview(
  BuildContext context,
  AppController controller,
  String site,
  ValueNotifier<bool> owner,
) {
  final lock = AppLockScope.maybeOf(context);
  if (!owner.value ||
      lock == null ||
      !lock.accessible ||
      ModalRoute.of(context)?.isCurrent != true) {
    return;
  }
  final review = controller.beginSiteOverview(site);
  Navigator.of(context).push<void>(
    _SiteRoute(builder: (_) => _SitePage(controller, lock, owner, review)),
  );
}

class _SiteRoute extends MaterialPageRoute<void> {
  _SiteRoute({required super.builder});
  bool covered = false;
  VoidCallback? onCover;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && !covered) {
      covered = true;
      onCover?.call();
    }
    super.didChangeNext(nextRoute);
  }
}

class _SitePage extends StatefulWidget {
  const _SitePage(this.controller, this.lock, this.owner, this.review);
  final AppController controller;
  final AppLockController lock;
  final ValueNotifier<bool> owner;
  final SiteOverviewReview? review;
  @override
  State<_SitePage> createState() => _SiteState();
}

class _SiteState extends State<_SitePage> with WidgetsBindingObserver {
  _SiteRoute? route;
  bool retired = false;
  String? loading;
  final handles = <String, SavedOfflineCountsReview>{};
  final samples = <String, OfflineOverview>{};
  final ageAtReveal = <String, String>{};
  final unavailable = <String>{};
  final deadlines = <String, Timer>{};
  Timer? periodic, readDeadline;
  Completer<OfflineOverview?>? abandonRead;
  bool get valid {
    final life = WidgetsBinding.instance.lifecycleState;
    final review = widget.review;
    return !retired &&
        mounted &&
        widget.owner.value &&
        widget.lock.accessible &&
        route?.covered == false &&
        route?.isCurrent == true &&
        (life == null || life == AppLifecycleState.resumed) &&
        (review == null || widget.controller.siteOverviewCurrent(review));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.owner.addListener(check);
    widget.lock.addListener(check);
    widget.controller.addListener(check);
    widget.controller.repository.siteOverviewChanges.addListener(check);
    widget.controller.repository.savedOfflineCountsChanges.addListener(check);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = ModalRoute.of(context);
    if (route == null && r is _SiteRoute) {
      route = r;
      r.onCover = retire;
      // Samples also retain an exact expiry timer. This bounded poll notices
      // clock adjustments and local metadata changes made by a second owner.
      if (widget.review != null) {
        periodic = Timer.periodic(const Duration(seconds: 1), (_) => check());
      }
    }
    if (!identical(route, r) ||
        !identical(AppLockScope.maybeOf(context), widget.lock) ||
        !valid) {
      clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) retire();
  }

  void clear() {
    retired = true;
    loading = null;
    samples.clear();
    ageAtReveal.clear();
    handles.clear();
    unavailable.clear();
    periodic?.cancel();
    readDeadline?.cancel();
    final abandoned = abandonRead;
    abandonRead = null;
    if (abandoned != null && !abandoned.isCompleted) abandoned.complete(null);
    for (final t in deadlines.values) {
      t.cancel();
    }
    deadlines.clear();
  }

  void repaint() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    } else {
      setState(() {});
    }
  }

  void retire() {
    if (retired) return;
    clear();
    repaint();
  }

  bool handlesCurrent() {
    final now = widget.controller.savedCountsPreviewTime;
    for (final e in handles.entries) {
      final p = widget.review!.members.firstWhere((p) => p.id == e.key);
      if (widget.controller.siteCountConsent(p) != true ||
          !widget.controller.repository.siteCountReviewCurrent(e.value, now)) {
        return false;
      }
    }
    return true;
  }

  void check() {
    if (retired) return;
    if (!valid) {
      retire();
      return;
    }
    if (!handlesCurrent()) {
      retire();
      return;
    }
    // No periodic re-rendering of the scrollable board unless visible row
    // eligibility changed; consent changes may arrive without count changes.
    final flags = widget.review?.members
        .map(widget.controller.siteCountConsent)
        .toList();
    if (flags != null && !listEquals(flags, _lastFlags)) {
      _lastFlags = flags;
      repaint();
    }
  }

  List<bool?>? _lastFlags;
  String formatAge(Duration age) {
    if (age.inDays > 0) return '${age.inDays} day${age.inDays == 1 ? "" : "s"}';
    if (age.inHours > 0) {
      return '${age.inHours} hour${age.inHours == 1 ? "" : "s"}';
    }
    if (age.inMinutes > 0) {
      return '${age.inMinutes} minute${age.inMinutes == 1 ? "" : "s"}';
    }
    return 'less than a minute';
  }

  Future<void> reveal(ConnectionProfile p) async {
    final c = widget.controller, site = widget.review;
    if (site == null ||
        !valid ||
        loading != null ||
        handles.containsKey(p.id) ||
        unavailable.contains(p.id)) {
      return;
    }
    final h = c.beginSiteMemberCounts(site, p);
    if (h == null) {
      unavailable.add(p.id);
      repaint();
      return;
    }
    handles[p.id] = h;
    loading = p.id;
    repaint();
    try {
      final abandoned = abandonRead = Completer<OfflineOverview?>();
      readDeadline = Timer(const Duration(seconds: 5), retire);
      final sample = await Future.any<OfflineOverview?>([
        abandoned.future,
        c.repository.readReviewedOfflineCounts(
          h,
          now: () => c.savedCountsPreviewTime,
          authorize: () =>
              valid &&
              c.siteCountConsent(p) == true &&
              identical(handles[p.id], h),
        ),
      ]);
      readDeadline?.cancel();
      abandonRead = null;
      if (!valid ||
          !handlesCurrent() ||
          !identical(handles[p.id], h) ||
          sample == null) {
        retire();
        return;
      }
      final now = c.savedCountsPreviewTime;
      final remaining = c.repository.remainingSavedCountsTime(h, now);
      if (remaining == null) {
        retire();
        return;
      }
      deadlines[p.id] = Timer(remaining, retire);
      samples[p.id] = sample;
      ageAtReveal[p.id] = formatAge(now.difference(sample.fetchedAt));
      loading = null;
      repaint();
    } on Object {
      retire();
    }
  }

  @override
  void dispose() {
    clear();
    route?.onCover = null;
    WidgetsBinding.instance.removeObserver(this);
    widget.owner.removeListener(check);
    widget.lock.removeListener(check);
    widget.controller.removeListener(check);
    widget.controller.repository.siteOverviewChanges.removeListener(check);
    widget.controller.repository.savedOfflineCountsChanges.removeListener(
      check,
    );
    super.dispose();
  }

  Widget row(ConnectionProfile p) {
    final sample = samples[p.id];
    final consent = widget.controller.siteCountConsent(p);
    return SettingsRule(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.name, style: Theme.of(context).textTheme.titleMedium),
            if (consent == false)
              const Text('Saved counts are turned off.')
            else if (consent != true || unavailable.contains(p.id))
              const Text('No eligible saved observation from this app session.')
            else if (sample == null)
              TextButton(
                key: ValueKey('site-show-${p.id}'),
                onPressed: loading != null ? null : () => reveal(p),
                child: Text(
                  loading == p.id ? 'Checking…' : 'Show saved counts',
                  semanticsLabel: loading == p.id
                      ? 'Checking saved counts for ${p.name}'
                      : 'Show saved counts for ${p.name}',
                ),
              )
            else ...[
              Text(
                'Observed: ${sample.fetchedAt.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC',
              ),
              Text('Age at reveal: ${ageAtReveal[p.id]}'),
              Text(
                'Visible nodes: ${sample.totalNodes} (${sample.onlineNodes} online)',
              ),
              Text('Visible workloads: ${sample.totalGuests}'),
              Text(
                'Running: ${sample.runningGuests} · Stopped: ${sample.stoppedGuests}',
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final site = widget.review;
    if (!retired && (!valid || !handlesCurrent())) clear();
    return Scaffold(
      appBar: AppBar(title: const Text('Site overview')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (retired)
              const Text('Overview closed. Reopen the site from Connections.')
            else if (site == null)
              const Text(
                'Site overview unavailable. Use a distinct group name and distinct connection names within the group. This review supports up to 16 connections per group and 128 saved connections.',
              )
            else ...[
              Text(
                'Site: ${site.site}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Local saved observations, not live. Reveal each connection separately. Connections can overlap or have different permissions. No site total or health status is inferred.',
              ),
              for (final p in site.members) row(p),
            ],
          ],
        ),
      ),
    );
  }
}
