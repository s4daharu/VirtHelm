import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/connection_site_groups.dart';
import 'app_lock_screen.dart';

class _RenameRoute extends MaterialPageRoute<void> {
  _RenameRoute({required super.builder});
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

void openSiteGroupRename(
  BuildContext context,
  AppController app,
  SiteGroupRenameReview review,
  ValueNotifier<bool> owner,
  bool Function() selectionCurrent,
) {
  final lock = AppLockScope.maybeOf(context);
  if (lock == null ||
      !lock.accessible ||
      !owner.value ||
      !selectionCurrent() ||
      !app.siteGroupRenameCurrent(review) ||
      ModalRoute.of(context)?.isCurrent != true) {
    return;
  }
  Navigator.of(context).push<void>(
    _RenameRoute(
      builder: (_) => _RenamePage(app, review, lock, owner, selectionCurrent),
    ),
  );
}

class _RenamePage extends StatefulWidget {
  const _RenamePage(
    this.app,
    this.review,
    this.lock,
    this.owner,
    this.selectionCurrent,
  );
  final AppController app;
  final SiteGroupRenameReview review;
  final AppLockController lock;
  final ValueNotifier<bool> owner;
  final bool Function() selectionCurrent;
  @override
  State<_RenamePage> createState() => _RenameState();
}

class _RenameState extends State<_RenamePage> with WidgetsBindingObserver {
  final input = TextEditingController();
  _RenameRoute? route;
  String? preview, result;
  bool retired = false, busy = false;
  Object edit = Object();

  bool get access {
    final life = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        !retired &&
        widget.owner.value &&
        widget.app.siteGroupRenameAccess(widget.review) &&
        widget.selectionCurrent() &&
        route?.covered == false &&
        route?.isCurrent == true &&
        widget.lock.accessible &&
        (life == null || life == AppLifecycleState.resumed);
  }

  void check() {
    if (!access ||
        (!busy &&
            result == null &&
            !widget.app.siteGroupRenameCurrent(widget.review))) {
      retire();
    }
  }

  void retire() {
    if (retired) return;
    retired = true;
    // Owner changes can arrive during parent reconciliation.
    scheduleMicrotask(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.owner.addListener(check);
    widget.lock.addListener(check);
    widget.app.addListener(check);
    widget.app.repository.siteOverviewChanges.addListener(check);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = ModalRoute.of(context);
    if (r is! _RenameRoute ||
        (route != null && !identical(route, r)) ||
        !identical(widget.lock, AppLockScope.maybeOf(context))) {
      retire();
    } else {
      route = r;
      r.onCover = retire;
      check();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) retire();
  }

  @override
  void dispose() {
    route?.onCover = null;
    WidgetsBinding.instance.removeObserver(this);
    widget.owner.removeListener(check);
    widget.lock.removeListener(check);
    widget.app.removeListener(check);
    widget.app.repository.siteOverviewChanges.removeListener(check);
    input.dispose();
    super.dispose();
  }

  bool current() => access && widget.app.siteGroupRenameCurrent(widget.review);

  void prepare(String candidate, Object identity) {
    if (busy ||
        preview != null ||
        !identical(edit, identity) ||
        !current() ||
        input.text != candidate ||
        !widget.review.accepts(candidate)) {
      return;
    }
    setState(() => preview = candidate);
  }

  Future<void> confirm(String candidate, Object identity) async {
    bool exact() =>
        access &&
        identical(edit, identity) &&
        preview == candidate &&
        input.text == candidate &&
        result == null;
    if (busy || !exact() || !current()) return;
    setState(() => busy = true);
    final saved = await widget.app.renameConnectionSite(
      widget.review,
      candidate,
      routeCurrent: exact,
    );
    if (!mounted || !access) return;
    setState(() {
      busy = false;
      result = switch (saved) {
        SiteGroupChange.saved =>
          'Group renamed. Select its new name in the site filter.',
        SiteGroupChange.unavailable
            when widget.app.repository.siteRenameUnconfirmed =>
          'Rename not confirmed. Fully restart VirtHelm before editing saved connections. No retry was made.',
        SiteGroupChange.unavailable =>
          'The metadata size limit would be exceeded. Nothing was saved.',
        _ => 'Review expired. Reopen from Connections.',
      };
      preview = null;
      edit = Object();
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentEdit = edit, candidate = input.text, reviewed = preview;
    final message = !access
        ? 'Review expired. Reopen from Connections.'
        : busy
        ? 'Saving local group…'
        : result ??
              (!current() ? 'Review expired. Reopen from Connections.' : null);
    return Scaffold(
      appBar: AppBar(title: const Text('Rename site group')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (message != null)
              Text(message)
            else if (reviewed == null) ...[
              Text('Current group: ${widget.review.source}'),
              const SizedBox(height: 12),
              TextField(
                key: const Key('site-rename-input'),
                controller: input,
                maxLength: 40,
                decoration: InputDecoration(
                  labelText: 'New group name',
                  errorText:
                      candidate.isNotEmpty && !widget.review.accepts(candidate)
                      ? 'Use a new, distinct site group name.'
                      : null,
                ),
                onChanged: (_) => setState(() {
                  edit = Object();
                }),
              ),
              FilledButton(
                onPressed: widget.review.accepts(candidate)
                    ? () => prepare(candidate, currentEdit)
                    : null,
                child: const Text('Preview rename'),
              ),
            ] else ...[
              Text(
                '${widget.review.source} → $reviewed',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                'All ${widget.review.members.length} saved connections in this group:',
              ),
              for (final p in widget.review.members)
                ListTile(
                  title: Text(p.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.endpoint),
                      Text(
                        p.allowInvalidCertificates
                            ? 'TLS unverified'
                            : 'TLS verification on',
                      ),
                    ],
                  ),
                ),
              const Text(
                'Only the local site labels change. No connection is switched or contacted.',
              ),
              FilledButton(
                onPressed: () => confirm(reviewed, currentEdit),
                child: const Text('Confirm rename'),
              ),
              TextButton(
                onPressed: () {
                  if (!current() || busy || !identical(edit, currentEdit)) {
                    return;
                  }
                  setState(() {
                    preview = null;
                    edit = Object();
                  });
                },
                child: const Text('Edit name'),
              ),
            ],
            TextButton(
              onPressed: () {
                if (route?.isCurrent == true) Navigator.of(context).pop();
              },
              child: Text(message == null ? 'Cancel' : 'Close'),
            ),
          ],
        ),
      ),
    );
  }
}
