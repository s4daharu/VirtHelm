import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, PlatformException, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_snapshot_contents.dart';
import 'package:virthelm/core/pbs_endpoint_presets.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/pbs_browser_page.dart';
import 'package:virthelm/ui/theme.dart';

typedef _Session = ({String version, PbsRows<String> stores});

final class _PbsLockPlatform implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      AppLockProof.verified;
  @override
  Future<void> commitPolicy(AppLockAction action) async =>
      throw StateError('Only local unlock checks are expected.');
}

class _Browser implements PbsBrowserGateway {
  final calls = <String>[];
  Completer<_Session>? pendingOpen;
  Completer<PbsSnapshotRows>? pendingSnapshots;
  PbsSnapshotRows? snapshotRows;
  PbsRows<String> stores = const PbsRows(items: ['lab-vault']);
  PbsRows<String> namespaceRows = const PbsRows(items: ['tenant/books']);
  PbsRows<PbsGroup> groupRows = const PbsRows(
    items: [(type: 'ct', id: '101', count: 1)],
  );
  int cancellations = 0;
  bool closed = false;

  @override
  Future<_Session> open() async {
    calls.add('open');
    return pendingOpen?.future ?? (version: '4.2.11', stores: stores);
  }

  @override
  Future<PbsRows<String>> namespaces(String store) async {
    calls.add('namespace/$store');
    return namespaceRows;
  }

  @override
  Future<PbsRows<PbsGroup>> groups(String store, String ns) async {
    calls.add('groups/$store/$ns');
    return groupRows;
  }

  @override
  Future<PbsSnapshotRows> snapshots(
    String store,
    String ns,
    PbsGroup group,
  ) async {
    calls.add('snapshots/$store/$ns/${group.type}/${group.id}');
    return pendingSnapshots?.future ??
        snapshotRows ??
        PbsSnapshotRows(
          items: [
            (
              time: DateTime.utc(2026, 12, 5, 12),
              protected: true,
              verification: PbsVerification.passed,
              reportedSizeBytes: 2 * 1024 * 1024 * 1024,
            ),
          ],
        );
  }

  PbsUsageHistory? history;
  Completer<PbsUsageHistory>? pendingHistory;
  PbsFailure? historyFailure;
  @override
  Future<PbsUsageHistory> usageHistory(String store) async {
    calls.add('history/$store');
    if (historyFailure case final failure?) throw failure;
    return pendingHistory?.future ??
        history ??
        PbsUsageHistory.fromRows([
          {'time': 0, 'used': 0, 'total': 10240},
          {'time': 1800, 'used': 2048, 'total': 10240},
          {'time': 3600},
          {'time': 86400, 'used': 3072, 'total': 10240},
        ], store: store);
  }

  Completer<PbsStorageMetrics>? pendingMetrics;
  PbsFailure? metricsFailure;
  PbsStorageMetrics metrics = (
    backend: PbsStorageBackend.s3,
    capacity: (total: 4096, used: 1024, available: 2048),
    traffic: (
      downloaded: 1024,
      uploaded: 2048,
      gets: 10,
      puts: 0,
      posts: 3,
      heads: 5,
      deletes: 1,
    ),
  );
  @override
  Future<PbsStorageMetrics> storageMetrics(String store) async {
    calls.add('metrics/$store');
    if (metricsFailure case final failure?) throw failure;
    return pendingMetrics?.future ?? metrics;
  }

  Completer<PbsGarbageCollectionStatus>? gcStatus;
  PbsFailure? gcFailure;

  @override
  Future<PbsGarbageCollectionStatus> garbageCollectionStatus(
    String store,
  ) async {
    calls.add('gc/$store');
    if (gcFailure case final failure?) throw failure;
    return gcStatus?.future ??
        (
          endedAt: DateTime.utc(2026, 5, 1, 12),
          nextAt: DateTime.utc(2026, 5, 8, 12),
          outcome: PbsJobOutcome.warnings,
          incomplete: false,
        );
  }

  PbsRows<PbsVerificationJob> verifyRows = const PbsRows(items: []);
  Completer<PbsRows<PbsVerificationJob>>? pendingVerify;
  PbsFailure? verifyFailure;

  @override
  Future<PbsRows<PbsVerificationJob>> verificationJobs(String store) async {
    calls.add('verify/$store');
    if (verifyFailure case final failure?) throw failure;
    return pendingVerify?.future ?? verifyRows;
  }

  void respondWithJobs(List<PbsVerificationJob> jobs, {bool partial = false}) {
    verifyRows = PbsRows(items: jobs, truncated: partial);
    pruneRows = PbsRows(
      items: [
        for (final job in jobs)
          (
            id: job.id,
            namespace: job.namespace,
            scheduling: PbsPruneScheduling.disabled,
            rules: PbsPruneRules.notReported,
            report: job.report,
          ),
      ],
      truncated: partial,
    );
    syncRows = PbsRows(
      items: [
        for (final job in jobs)
          (
            id: job.id,
            namespace: job.namespace,
            direction: PbsSyncDirection.pull,
            report: job.report,
          ),
      ],
      truncated: partial,
    );
  }

  PbsRows<PbsSyncJob> syncRows = const PbsRows(items: []);
  Completer<PbsRows<PbsSyncJob>>? pendingSync;
  @override
  Future<PbsRows<PbsSyncJob>> syncJobs(String store) async {
    calls.add('sync/$store');
    return pendingSync?.future ?? syncRows;
  }

  PbsRows<PbsPruneJob> pruneRows = const PbsRows(items: []);
  Completer<PbsRows<PbsPruneJob>>? pendingPrune;
  PbsFailure? pruneFailure;

  @override
  Future<PbsRows<PbsPruneJob>> pruneJobs(String store) async {
    calls.add('prune/$store');
    if (pruneFailure case final failure?) throw failure;
    return pendingPrune?.future ?? pruneRows;
  }

  @override
  void cancelPendingRead() => cancellations++;

  @override
  void close() => closed = true;
}

Future<void> _mount(
  WidgetTester tester,
  _Browser browser, {
  PbsPresetRepository? presets,
  Brightness brightness = Brightness.dark,
  Size size = const Size(320, 680),
  double textScale = 2,
  void Function(PbsConnection)? onConnect,
  AppLockController? appLock,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(brightness, highContrast: true),
      builder: (context, child) {
        final content = MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
        return appLock == null
            ? content
            : AppLockScope(lock: appLock, child: content);
      },
      onGenerateRoute: (_) => PbsBrowserRoute(
        builder: (_) => PbsBrowserPage(
          presetRepository: presets,
          gatewayFactory: (connection) {
            onConnect?.call(connection);
            return browser;
          },
        ),
      ),
    ),
  );
}

Finder _scroll(String key) => find
    .descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _bring(WidgetTester tester, Finder target, String list) async {
  await tester.scrollUntilVisible(
    target.hitTestable(),
    190,
    scrollable: _scroll(list),
  );
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester) async {
  for (final (id, value) in [
    ('pbs-address', 'pbs.invalid'),
    ('pbs-token', 'audit@pbs!phone'),
    ('pbs-secret', 'example-secret'),
  ]) {
    final field = find.byKey(Key(id));
    await _bring(tester, field, 'pbs-connect-list');
    final input = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(input.enableIMEPersonalizedLearning, isFalse);
    expect(input.obscureText, id == 'pbs-secret');
    await tester.enterText(field, value);
    await tester.pumpAndSettle();
  }
  final connect = find.byKey(const Key('pbs-connect'));
  await _bring(tester, connect, 'pbs-connect-list');
  await tester.tap(connect);
}

final class _PresetStorage implements PbsPresetStorage {
  String? saved;
  Completer<bool>? pendingWrite;
  int writes = 0;

  @override
  Object? read() => saved;

  @override
  Future<void> reload() async {}

  @override
  Future<bool> write(String value) async {
    writes++;
    final ok = await (pendingWrite?.future ?? Future.value(true));
    if (ok) saved = value;
    return ok;
  }
}

Future<void> _formInput(WidgetTester tester, String key, String text) async {
  final field = find.byKey(Key(key));
  await _bring(tester, field, 'pbs-connect-list');
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> _startOfPbsForm(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.drag(
    find.byKey(const Key('pbs-connect-list')),
    const Offset(0, 1400),
  );
  await tester.pumpAndSettle();
}

String _value(WidgetTester tester, String id) =>
    tester.widget<TextFormField>(find.byKey(Key(id))).controller!.text;

final _earlyPoint = DateTime.utc(2026, 12, 5, 12);
final _latePoint = DateTime.utc(2026, 12, 7, 14);

PbsSnapshotRows _samplePair() => PbsSnapshotRows(
  truncated: true,
  items: [
    (
      time: _latePoint,
      protected: false,
      verification: PbsVerification.notReported,
      reportedSizeBytes: null,
    ),
    (
      time: _earlyPoint,
      protected: null,
      verification: PbsVerification.passed,
      reportedSizeBytes: 1024,
    ),
  ],
);

Finder _comparePoint(DateTime time) =>
    find.byKey(ValueKey('pbs-compare-snapshot-${time.microsecondsSinceEpoch}'));

Future<void> _near(
  WidgetTester tester,
  Finder target,
  String list,
  double step,
) async {
  if (target.hitTestable().evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target.hitTestable(),
      step,
      scrollable: _scroll(list),
    );
  }
  await tester.pumpAndSettle();
}

Future<void> _tapPbsRow(WidgetTester tester, String label, String list) async {
  final row = find.text(label);
  await _bring(tester, row, list);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

Future<void> _openRecoveryPoints(
  WidgetTester tester,
  _Browser browser, {
  AppLockController? appLock,
}) async {
  await _mount(tester, browser, appLock: appLock);
  await _fill(tester);
  await tester.pumpAndSettle();
  await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
  await _tapPbsRow(tester, 'tenant/books', 'pbs-namespaces');
  await _tapPbsRow(tester, 'ct/101', 'pbs-groups');
}

Future<void> _selectPoint(WidgetTester tester, DateTime time) async {
  final button = _comparePoint(time);
  await _bring(tester, button, 'pbs-snapshots');
  await tester.tap(button.hitTestable());
  await tester.pumpAndSettle();
}

void _incidentTimeTests() {
  const list = 'pbs-snapshots';
  final open = find.byKey(const Key('pbs-incident-open'));
  final field = find.byKey(const Key('pbs-incident-time'));
  final submit = find.byKey(const Key('pbs-incident-submit'));
  final result = find.byKey(const Key('pbs-incident-result'));
  Future<void> edit(WidgetTester t, String value) async {
    await _bring(t, field, list);
    await t.enterText(field, value);
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
  }

  testWidgets(
    'incident-time finder searches hidden loaded rows at 320dp/200% without I/O',
    (tester) async {
      final browser = _Browser()..snapshotRows = _samplePair();
      await _openRecoveryPoints(tester, browser);
      final calls = List.of(browser.calls);
      final filter = find.byKey(const Key('pbs-filter'));
      await _bring(tester, filter, list);
      await tester.enterText(filter, 'no-such-date');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await edit(tester, '2026-12-05 12:00');
      await _bring(tester, submit, list);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      await _bring(tester, result, list);
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining('At the incident time'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining('2026-12-07 14:00:00 UTC'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: result, matching: find.textContaining('partially')),
        findsOneWidget,
      );
      await _near(tester, field, list, -150);
      await edit(tester, '2026-02-30 00:00');
      expect(result, findsNothing);
      await _bring(tester, submit, list);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter a valid UTC'), findsOneWidget);
      expect(result, findsNothing);
      expect(tester.takeException(), isNull);
      expect(browser.calls, calls);
    },
  );

  testWidgets(
    'a sole disputed incident-time result stays withheld and a same-frame cover retires it',
    (tester) async {
      final snapshot = _samplePair().items.first;
      final browser = _Browser()
        ..snapshotRows = PbsSnapshotRows(
          items: [snapshot],
          malformed: 1,
          disputedEpochMicros: {snapshot.time.microsecondsSinceEpoch},
        );
      await _openRecoveryPoints(tester, browser);
      final original = List.of(browser.calls);
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await edit(tester, '2026-12-07 14:00:00');
      await _bring(tester, submit, list);
      final stale = tester.widget<OutlinedButton>(submit).onPressed!;
      stale();
      await tester.pumpAndSettle();
      await _bring(
        tester,
        find.text('Disputed timestamp. Snapshot details withheld.'),
        list,
      );
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining('Reported protection'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining('No timestamp on this side'),
        ),
        findsOneWidget,
      );
      final context = tester.element(result);
      final navigator = Navigator.of(context);
      unawaited(
        showGeneralDialog<void>(
          context: context,
          transitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      );
      navigator.pop();
      stale();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
      expect(result, findsNothing);
      expect(browser.closed, isTrue);
      expect(browser.calls, original);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a PBS response change retires the incident time and old callback',
    (tester) async {
      final browser = _Browser()..snapshotRows = _samplePair();
      await _openRecoveryPoints(tester, browser);
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await edit(tester, '2026-12-07 14:00:00');
      await _bring(tester, submit, list);
      final stale = tester.widget<OutlinedButton>(submit).onPressed!;
      stale();
      await tester.pumpAndSettle();
      final pending = Completer<PbsSnapshotRows>();
      browser.pendingSnapshots = pending;
      final reload = find.byKey(const Key('pbs-reload'));
      await _near(tester, reload, list, -180);
      await tester.tap(reload);
      stale();
      await tester.pump();
      expect(result, findsNothing);
      pending.complete(_samplePair());
      await tester.pumpAndSettle();
      stale();
      expect(result, findsNothing);
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, field, list);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}

void _pairedRecoveryPointTests() {
  const snapshots = 'pbs-snapshots';
  final pair = find.byKey(const Key('pbs-snapshot-comparison'));
  final clear = find.byKey(const Key('pbs-clear-snapshot-comparison'));
  final reload = find.byKey(const Key('pbs-reload'));

  testWidgets(
    'PBS compares two chosen reported points, privately and without I/O at 320dp/200%',
    (tester) async {
      final browser = _Browser()..snapshotRows = _samplePair();
      await _openRecoveryPoints(tester, browser);
      final knownCalls = List<String>.of(browser.calls);
      await _selectPoint(tester, _latePoint);
      expect(pair, findsNothing);
      await _selectPoint(tester, _earlyPoint);
      tester.state<ScrollableState>(_scroll(snapshots)).position.jumpTo(0);
      await tester.pumpAndSettle();
      final later = find.text('Later selected point');
      await _bring(tester, later, snapshots);
      expect(pair, findsOneWidget);
      expect(find.text('Earlier selected point'), findsOneWidget);
      expect(find.text('Reported verification: Passed'), findsOneWidget);
      expect(find.text('Reported verification: Not reported'), findsOneWidget);
      expect(find.text('Reported protection: Off'), findsOneWidget);
      expect(find.text('Reported protection: Not reported'), findsOneWidget);
      expect(find.text('Reported size: Not reported'), findsOneWidget);
      expect(
        find.text('Reported timestamps are 2 days, 2 hours apart.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('This loaded response is partial'),
        findsOneWidget,
      );
      expect(find.textContaining('does not test a restore'), findsOneWidget);
      expect(
        find.textContaining('Counts withheld: the loaded snapshot response'),
        findsOneWidget,
      );
      expect(find.textContaining('audit@pbs'), findsNothing);
      expect(find.textContaining('example-secret'), findsNothing);
      expect(browser.calls, knownCalls);
      await _near(tester, clear, snapshots, -180);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(pair, findsNothing);
      expect(browser.calls, knownCalls);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PBS pairs reported entry categories at 320dp/200% without a second read',
    (tester) async {
      final browser = _Browser()
        ..snapshotRows = PbsSnapshotRows(
          items: _samplePair().items,
          reportedContents: {
            _earlyPoint.microsecondsSinceEpoch:
                PbsSnapshotContents.fromReported([]),
            _latePoint.microsecondsSinceEpoch: PbsSnapshotContents.fromReported(
              [
                {'filename': 'private-disk.fidx'},
                {'filename': 'index.json.blob'},
              ],
            ),
          },
        );
      await _openRecoveryPoints(tester, browser);
      final baseline = List.of(browser.calls);
      await _selectPoint(tester, _latePoint);
      await _selectPoint(tester, _earlyPoint);
      tester.state<ScrollableState>(_scroll(snapshots)).position.jumpTo(0);
      await tester.pumpAndSettle();
      await _bring(tester, find.text('Later selected point'), snapshots);
      expect(find.text('Reported entry categories'), findsOneWidget);
      final count = find.text('Fixed indexes: earlier 0, later 1');
      await _bring(tester, count, snapshots);
      expect(
        find.text('Manifest filename: earlier 0, later 1'),
        findsOneWidget,
      );
      expect(
        find.text('Earlier point: PBS reported an empty entry list.'),
        findsOneWidget,
      );
      expect(find.textContaining('private-disk'), findsNothing);
      expect(find.textContaining('index.json.blob'), findsNothing);
      expect(browser.calls, baseline);
      await _near(tester, clear, snapshots, -180);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(count, findsNothing);
      expect(browser.calls, baseline);
      browser.snapshotRows = PbsSnapshotRows(
        items: _samplePair().items,
        reportedContents: {
          _earlyPoint.microsecondsSinceEpoch: PbsSnapshotContents.fromReported(
            [],
          ),
        },
      );
      await _near(tester, reload, snapshots, -180);
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await _selectPoint(tester, _latePoint);
      await _selectPoint(tester, _earlyPoint);
      tester.state<ScrollableState>(_scroll(snapshots)).position.jumpTo(0);
      await tester.pumpAndSettle();
      await _bring(
        tester,
        find.text('Counts withheld for both points.'),
        snapshots,
      );
      expect(count, findsNothing);
      expect(
        find.text('Earlier point: PBS reported an empty entry list.'),
        findsOneWidget,
      );
      expect(
        find.text('Later point: PBS did not report an entry list.'),
        findsOneWidget,
      );
      expect(browser.calls, [...baseline, baseline.last]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PBS keeps disputed timestamps browse-only and caps the selection at two',
    (tester) async {
      final third = DateTime.utc(2026, 12, 8, 12);
      final disputed = DateTime.utc(2026, 12, 9, 12);
      PbsSnapshot point(DateTime time) => (
        time: time,
        protected: null,
        verification: PbsVerification.unrecognized,
        reportedSizeBytes: null,
      );
      final browser = _Browser()
        ..snapshotRows = PbsSnapshotRows(
          items: [..._samplePair().items, point(third), point(disputed)],
          malformed: 1,
          disputedEpochMicros: {disputed.microsecondsSinceEpoch},
        );
      await _openRecoveryPoints(tester, browser);
      final baseline = List<String>.of(browser.calls);
      await _selectPoint(tester, _latePoint);
      await _selectPoint(tester, _earlyPoint);
      final thirdControl = _comparePoint(third);
      await _bring(tester, thirdControl, snapshots);
      expect(tester.widget<TextButton>(thirdControl).onPressed, isNull);
      await _bring(tester, find.text('2026-12-09 12:00:00 UTC'), snapshots);
      expect(_comparePoint(disputed), findsNothing);
      expect(
        find.byKey(
          ValueKey('pbs-inspect-snapshot-${disputed.microsecondsSinceEpoch}'),
        ),
        findsNothing,
      );
      expect(browser.calls, baseline);
      expect(tester.takeException(), isNull);
    },
  );

  for (final authRejected in [false, true]) {
    testWidgets(
      'reload retires the exact pairing and stale selections: authRejected=$authRejected',
      (tester) async {
        final browser = _Browser()..snapshotRows = _samplePair();
        await _openRecoveryPoints(tester, browser);
        final old = _comparePoint(_latePoint);
        await _bring(tester, old, snapshots);
        final staleTap = tester.widget<TextButton>(old).onPressed!;
        await tester.tap(old);
        await tester.pumpAndSettle();
        final incoming = browser.pendingSnapshots =
            Completer<PbsSnapshotRows>();
        await _near(tester, reload, snapshots, -180);
        await tester.tap(reload);
        await tester.pump();
        staleTap();
        expect(pair, findsNothing);
        expect(clear, findsNothing);
        if (authRejected) {
          incoming.completeError(
            const PbsFailure(PbsFailureKind.authentication),
          );
        } else {
          incoming.complete(_samplePair());
        }
        await tester.pumpAndSettle();
        staleTap();
        await tester.pumpAndSettle();
        expect(browser.closed, authRejected);
        expect(pair, findsNothing);
        expect(clear, findsNothing);
        if (authRejected) {
          expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
        } else {
          expect(find.byKey(const Key(snapshots)), findsOneWidget);
          await _selectPoint(tester, _earlyPoint);
          expect(pair, findsNothing);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'leaving a PBS namespace cannot carry a pair to a sibling with the same group and dates',
    (tester) async {
      final browser = _Browser()
        ..snapshotRows = _samplePair()
        ..namespaceRows = const PbsRows(
          items: ['tenant/books', 'tenant/other'],
        );
      await _openRecoveryPoints(tester, browser);
      final button = _comparePoint(_latePoint);
      await _bring(tester, button, snapshots);
      final staleTap = tester.widget<TextButton>(button).onPressed!;
      await tester.tap(button);
      await tester.pumpAndSettle();
      final up = find.byKey(const Key('pbs-up'));
      await _near(tester, up, snapshots, -180);
      await tester.tap(up);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-groups')), findsOneWidget);
      await _bring(tester, up, 'pbs-groups');
      await tester.tap(up);
      await tester.pumpAndSettle();
      await _tapPbsRow(tester, 'tenant/other', 'pbs-namespaces');
      await _tapPbsRow(tester, 'ct/101', 'pbs-groups');
      final calls = List<String>.of(browser.calls);
      expect(calls.last, 'snapshots/lab-vault/tenant/other/ct/101');
      staleTap();
      await tester.pumpAndSettle();
      expect(clear, findsNothing);
      expect(pair, findsNothing);
      await _selectPoint(tester, _earlyPoint);
      expect(pair, findsNothing);
      expect(browser.calls, calls);
      expect(tester.takeException(), isNull);
    },
  );

  for (final background in [false, true]) {
    testWidgets(
      'PBS cover or background retires in-memory comparison: background=$background',
      (tester) async {
        final browser = _Browser()..snapshotRows = _samplePair();
        await _openRecoveryPoints(tester, browser);
        final button = _comparePoint(_latePoint);
        await _bring(tester, button, snapshots);
        final staleTap = tester.widget<TextButton>(button).onPressed!;
        await tester.tap(button);
        await tester.pumpAndSettle();
        final context = tester.element(button);
        final navigator = Navigator.of(context);
        final calls = List<String>.of(browser.calls);
        if (background) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else {
          unawaited(
            showGeneralDialog<void>(
              context: context,
              transitionDuration: Duration.zero,
              pageBuilder: (_, _, _) => const SizedBox(),
            ),
          );
          navigator.pop();
        }
        staleTap();
        await tester.pumpAndSettle();
        expect(browser.closed, isTrue);
        expect(browser.calls, calls);
        expect(pair, findsNothing);
        expect(clear, findsNothing);
        expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

void main() {
  testWidgets(
    'PBS handoff copies only its reviewed text and filters retire stale callbacks',
    (tester) async {
      const list = 'pbs-snapshots';
      final browser = _Browser()
        ..snapshotRows = PbsSnapshotRows(items: _samplePair().items);
      await _openRecoveryPoints(tester, browser);
      final calls = List.of(browser.calls);
      final writes = <String>[];
      final reads = <String>[];
      var clipboardDenied = false;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          if (clipboardDenied) {
            throw PlatformException(code: 'denied', message: 'private detail');
          }
          writes.add((call.arguments as Map)['text']! as String);
        } else if (call.method == 'Clipboard.getData') {
          reads.add(call.method);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final time = _samplePair().items.first.time;
      final row = find.byKey(
        ValueKey('pbs-inspect-snapshot-${time.microsecondsSinceEpoch}'),
      );
      await _bring(tester, row, list);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final open = find.byKey(const Key('pbs-handoff-preview'));
      final text = find.byKey(const Key('pbs-handoff-text'));
      final copy = find.byKey(const Key('pbs-handoff-copy'));
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, copy, list);
      expect(writes, isEmpty);
      final expected = tester.widget<Text>(text).data!;
      expect(
        expected,
        contains('Reported snapshot time: 2026-12-07 14:00:00 UTC'),
      );
      for (final id in [
        'lab-vault',
        'tenant/books',
        'ct/101',
        'pbs.invalid',
        'example-secret',
        'audit@pbs',
        'UPID',
      ]) {
        expect(expected, isNot(contains(id)));
      }
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(writes, [expected]);
      clipboardDenied = true;
      await _bring(tester, copy, list);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(find.text('Clipboard copy failed.'), findsOneWidget);
      expect(find.text('private detail'), findsNothing);
      clipboardDenied = false; // A stale attempt must be observable.
      final stale = tester.widget<FilledButton>(copy).onPressed!;
      final filter = find.byKey(const Key('pbs-filter'));
      await _near(tester, filter, list, -280);
      await tester.enterText(filter, 'hidden');
      await tester.enterText(filter, '');
      stale(); // Same-frame filter ABA must not resurrect the old preview.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(writes, [expected]);
      expect(reads, isEmpty);
      expect(text, findsNothing);
      expect(browser.calls, calls);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PBS handoff retires pending feedback on cover and withholds partial observations',
    (tester) async {
      const list = 'pbs-snapshots';
      final browser = _Browser()
        ..snapshotRows = PbsSnapshotRows(items: _samplePair().items);
      await _openRecoveryPoints(tester, browser);
      final reply = Completer<void>();
      var writes = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          writes++;
          await reply.future;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final time = _samplePair().items.first.time;
      final row = find.byKey(
        ValueKey('pbs-inspect-snapshot-${time.microsecondsSinceEpoch}'),
      );
      await _bring(tester, row, list);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final open = find.byKey(const Key('pbs-handoff-preview'));
      final copy = find.byKey(const Key('pbs-handoff-copy'));
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, copy, list);
      final stale = tester.widget<FilledButton>(copy).onPressed!;
      stale();
      await tester.pump();
      expect(writes, 1);
      final newPoint = find.byKey(
        ValueKey('pbs-inspect-snapshot-${_earlyPoint.microsecondsSinceEpoch}'),
      );
      await _bring(tester, newPoint, list);
      await tester.tap(newPoint);
      await tester.pumpAndSettle();
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, copy, list);
      expect(tester.widget<FilledButton>(copy).onPressed, isNull);
      final context = tester.element(copy);
      final navigator = Navigator.of(context);
      unawaited(
        showGeneralDialog<void>(
          context: context,
          transitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      );
      navigator.pop();
      stale();
      reply.complete();
      await tester.pumpAndSettle();
      expect(writes, 1);
      expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
      expect(find.text('Copied to clipboard.'), findsNothing);
      expect(browser.closed, isTrue);
      browser.snapshotRows = _samplePair();
      await _fill(tester);
      await tester.pumpAndSettle();
      await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
      await _tapPbsRow(tester, 'tenant/books', 'pbs-namespaces');
      await _tapPbsRow(tester, 'ct/101', 'pbs-groups');
      await _bring(tester, row, list);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(open, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PBS handoff held copy cannot cross a same-frame app lock and unlock',
    (tester) async {
      const list = 'pbs-snapshots';
      final lock = AppLockController(_PbsLockPlatform());
      addTearDown(lock.dispose);
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      expect(lock.accessible, isTrue);
      final browser = _Browser()
        ..snapshotRows = PbsSnapshotRows(items: _samplePair().items);
      await _openRecoveryPoints(tester, browser, appLock: lock);
      final calls = List.of(browser.calls);
      var writes = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') writes++;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final row = find.byKey(
        ValueKey('pbs-inspect-snapshot-${_latePoint.microsecondsSinceEpoch}'),
      );
      final open = find.byKey(const Key('pbs-handoff-preview'));
      final copy = find.byKey(const Key('pbs-handoff-copy'));
      await _bring(tester, row, list);
      await tester.tap(row);
      await tester.pumpAndSettle();
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, copy, list);
      final stale = tester.widget<FilledButton>(copy).onPressed!;
      lock.profileChanged();
      expect(lock.accessible, isFalse);
      stale();
      await lock.authenticate(AppLockAction.open);
      expect(lock.accessible, isTrue);
      stale(); // No render frame between lock loss and this callback.
      await tester.pumpAndSettle();
      expect(writes, 0);
      expect(copy, findsNothing);
      expect(browser.calls, calls);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'snapshot counts compare the full loaded group without I/O and retire on child Reload',
    (tester) async {
      const list = 'pbs-snapshots';
      final a = DateTime.utc(2026, 12, 5);
      final points = List<PbsSnapshot>.generate(
        43,
        (i) => (
          time: a.add(Duration(seconds: i)),
          protected: null,
          verification: PbsVerification.notReported,
          reportedSizeBytes: null,
        ),
      );
      final browser = _Browser()
        ..groupRows = const PbsGroupRows(
          countScopeUsable: true,
          store: 'lab-vault',
          namespace: 'tenant/books',
          items: [
            (type: 'ct', id: '101', count: 9007199254740991),
            (type: 'vm', id: '101', count: 2),
          ],
        )
        ..snapshotRows = PbsSnapshotRows(items: points);
      await _openRecoveryPoints(tester, browser);
      final calls = List.of(browser.calls);
      final filter = find.byKey(const Key('pbs-filter'));
      await _bring(tester, filter, list);
      await tester.enterText(filter, 'no results');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final open = find.byKey(const Key('pbs-snapshot-counts-open'));
      final panel = find.byKey(const Key('pbs-snapshot-counts-result'));
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, panel, list);
      expect(
        find.text('Group list reported: 9007199254740991'),
        findsOneWidget,
      );
      expect(find.text('Snapshot rows returned: 43'), findsOneWidget);
      expect(find.text('The reported counts differ.'), findsOneWidget);
      expect(browser.calls, calls);
      final staleClose = tester.widget<TextButton>(open).onPressed!;
      await _near(tester, find.byKey(const Key('pbs-reload')), list, -180);
      browser.pendingSnapshots = Completer<PbsSnapshotRows>();
      await tester.tap(find.byKey(const Key('pbs-reload')));
      staleClose();
      await tester.pump();
      expect(panel, findsNothing);
      browser.pendingSnapshots!.complete(PbsSnapshotRows(items: points));
      await tester.pumpAndSettle();
      scrollBack() =>
          _near(tester, find.byKey(const Key('pbs-up')), list, -180);
      expect(open, findsNothing);
      expect(browser.calls, [...calls, calls.last]);
      await scrollBack();
      await tester.tap(find.byKey(const Key('pbs-up')));
      await tester.pumpAndSettle();
      browser.pendingSnapshots = null;
      browser.snapshotRows = PbsSnapshotRows(items: points, truncated: true);
      await _tapPbsRow(tester, 'ct/101', 'pbs-groups');
      expect(open, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'snapshot days edit and route changes retire the day and its callbacks',
    (tester) async {
      const list = 'pbs-snapshots';
      final browser = _Browser();
      await _openRecoveryPoints(tester, browser);
      final calls = List.of(browser.calls);
      final open = find.byKey(const Key('pbs-days-open'));
      final field = find.byKey(const Key('pbs-days-start'));
      final submit = find.byKey(const Key('pbs-days-submit'));
      final last = find.byKey(const Key('pbs-days-day-6'));
      final week = find.byKey(const Key('pbs-days-week'));
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, submit, list);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      await _bring(tester, last, list);
      await tester.tap(last);
      await tester.pumpAndSettle();
      await _bring(tester, find.text('12:00:00 UTC'), list);
      final stale = tester.widget<TextButton>(last).onPressed!;
      await _near(tester, field, list, -170);
      await tester.enterText(field, '2026-02-30');
      FocusManager.instance.primaryFocus?.unfocus();
      stale();
      await tester.pumpAndSettle();
      expect(week, findsNothing);
      await _bring(tester, submit, list);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter a valid start date'), findsOneWidget);
      await _near(tester, field, list, -170);
      await tester.enterText(field, '2026-12-05');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _bring(tester, submit, list);
      final retiredSubmit = tester.widget<OutlinedButton>(submit).onPressed!;
      final navigator = Navigator.of(tester.element(submit));
      unawaited(
        showGeneralDialog<void>(
          context: tester.element(submit),
          transitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      );
      navigator.pop();
      retiredSubmit();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
      expect(week, findsNothing);
      expect(browser.closed, isTrue);
      expect(browser.calls, calls);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'snapshot days browse dated observations and retire stale results on reload',
    (tester) async {
      const list = 'pbs-snapshots';
      final a = DateTime.utc(2026, 12, 5);
      final rows = List.generate(
        43,
        (i) => (
          time: a.add(Duration(seconds: i)),
          protected: null as bool?,
          verification: PbsVerification.notReported,
          reportedSizeBytes: null as int?,
        ),
      );
      final browser = _Browser()..snapshotRows = PbsSnapshotRows(items: rows);
      await _openRecoveryPoints(tester, browser);
      final calls = List.of(browser.calls);
      final open = find.byKey(const Key('pbs-days-open'));
      final input = find.byKey(const Key('pbs-days-start'));
      final submit = find.byKey(const Key('pbs-days-submit'));
      final day = find.byKey(const Key('pbs-days-day-0'));
      final more = find.byKey(const Key('pbs-days-more'));
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, input, list);
      await tester.enterText(input, '2026-12-05');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _bring(tester, submit, list);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      await _bring(tester, day, list);
      expect(find.textContaining('43 reported points'), findsOneWidget);
      await tester.tap(day);
      await tester.pumpAndSettle();
      await _bring(tester, more, list);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await _bring(tester, find.text('00:00:35 UTC'), list);
      final stale = tester.widget<TextButton>(more).onPressed!;
      expect(browser.calls, calls);
      await _near(tester, find.byKey(const Key('pbs-reload')), list, -540);
      browser.pendingSnapshots = Completer<PbsSnapshotRows>();
      await tester.tap(find.byKey(const Key('pbs-reload')));
      stale();
      await tester.pump();
      expect(find.byKey(const Key('pbs-days-week')), findsNothing);
      browser.pendingSnapshots!.complete(
        PbsSnapshotRows(items: rows, malformed: 1),
      );
      await tester.pumpAndSettle();
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, find.byKey(const Key('pbs-days-withheld')), list);
      expect(input, findsNothing);
      expect(browser.calls.length, calls.length + 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'snapshot counts do not reuse stale groups, cover callbacks or partial parent results',
    (tester) async {
      const list = 'pbs-snapshots';
      final browser = _Browser()
        ..groupRows = const PbsGroupRows(
          countScopeUsable: true,
          store: 'lab-vault',
          namespace: 'tenant/books',
          items: [(type: 'ct', id: '101', count: 0)],
        )
        ..snapshotRows = const PbsSnapshotRows(items: []);
      await _openRecoveryPoints(tester, browser);
      final open = find.byKey(const Key('pbs-snapshot-counts-open'));
      final panel = find.byKey(const Key('pbs-snapshot-counts-result'));
      await _bring(tester, open, list);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await _bring(tester, panel, list);
      expect(find.text('Group list reported: 0'), findsOneWidget);
      expect(find.text('Snapshot rows returned: 0'), findsOneWidget);
      expect(find.text('The reported counts match.'), findsOneWidget);
      final before = List.of(browser.calls);
      final stale = tester.widget<TextButton>(open).onPressed!;
      final context = tester.element(open);
      final navigator = Navigator.of(context);
      unawaited(
        showGeneralDialog<void>(
          context: context,
          transitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      );
      navigator.pop();
      stale();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
      expect(panel, findsNothing);
      expect(open, findsNothing);
      expect(browser.closed, isTrue);
      expect(browser.calls, before);
      browser.groupRows = const PbsGroupRows(
        countScopeUsable: false,
        store: 'lab-vault',
        namespace: 'tenant/books',
        items: [(type: 'ct', id: '101', count: 0)],
      );
      await _fill(tester);
      await tester.pumpAndSettle();
      await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
      await _tapPbsRow(tester, 'tenant/books', 'pbs-namespaces');
      await _tapPbsRow(tester, 'ct/101', 'pbs-groups');
      expect(open, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  for (final (button, list, family) in const [
    ('pbs-verification-jobs', 'pbs-verificationJobs', 'Verification jobs'),
    ('pbs-prune-jobs', 'pbs-pruneJobs', 'Prune jobs'),
    ('pbs-sync-jobs', 'pbs-syncJobs', 'Sync jobs'),
  ]) {
    testWidgets('$family maintenance window uses only current loaded rows', (
      tester,
    ) async {
      final browser = _Browser()
        ..respondWithJobs([
          for (var i = 0; i < 45; i++)
            (
              id: 'sample-$i',
              namespace: '',
              report: (
                outcome: PbsJobOutcome.unrecognized,
                endedAt: null,
                nextAt: i == 44 ? DateTime.utc(2000, 12, 20, 10, 30) : null,
                incomplete: true,
              ),
            ),
        ], partial: true);
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      final store = find.text('lab-vault');
      await _bring(tester, store, 'pbs-stores');
      await tester.tap(store);
      await tester.pumpAndSettle();
      await _bring(tester, find.byKey(Key(button)), 'pbs-namespaces');
      await tester.tap(find.byKey(Key(button)));
      await tester.pumpAndSettle();
      final calls = List.of(browser.calls);
      final open = find.byKey(const Key('pbs-window-open'));
      final filter = find.byKey(const Key('pbs-filter'));
      await _bring(tester, filter, list);
      await tester.enterText(filter, 'does-not-match');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        open.hitTestable(),
        -160,
        scrollable: _scroll(list),
      );
      await tester.tap(open);
      await tester.pumpAndSettle();
      Future<void> enter(String key, String value) async {
        final field = find.byKey(Key(key));
        await _bring(tester, field, list);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }

      await enter('pbs-window-start', '2000-12-20 10:30');
      await enter('pbs-window-end', '2000-12-20 11:30');
      final run = find.byKey(const Key('pbs-window-compare'));
      await _bring(tester, run, list);
      await tester.tap(run);
      await tester.pumpAndSettle();
      final result = find.byKey(const Key('pbs-window-result'));
      await _bring(tester, result, list);
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining(
            "Reported next times inside: ${family == 'Prune jobs' ? 0 : 1}",
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining('Some rows were omitted'),
        ),
        findsOneWidget,
      );
      if (family != 'Prune jobs') {
        expect(
          find.descendant(
            of: result,
            matching: find.textContaining('sample-44'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: result,
            matching: find.textContaining(
              'Already due at the read; execution not confirmed',
            ),
          ),
          findsOneWidget,
        );
      } else {
        expect(
          find.descendant(
            of: result,
            matching: find.textContaining('Disabled: 45'),
          ),
          findsOneWidget,
        );
      }
      expect(browser.calls, calls);
      await tester.scrollUntilVisible(
        run.hitTestable(),
        -140,
        scrollable: _scroll(list),
      );
      final oldRun = tester.widget<OutlinedButton>(run).onPressed!;
      final refresh = find.byKey(const Key('pbs-reload'));
      await tester.scrollUntilVisible(
        refresh.hitTestable(),
        -150,
        scrollable: _scroll(list),
      );
      await tester.tap(refresh);
      oldRun();
      await tester.pumpAndSettle();
      expect(result, findsNothing);
      await _bring(tester, open, list);
      expect(find.byKey(const Key('pbs-window-start')), findsNothing);
      final oldOpen = tester.widget<TextButton>(open).onPressed!;
      final nav = Navigator.of(tester.element(open));
      unawaited(
        nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
      );
      nav.pop();
      oldOpen();
      oldRun();
      await tester.pumpAndSettle();
      expect(browser.closed, isTrue);
      expect(result, findsNothing);
      expect(open, findsNothing);
      expect(browser.calls.length, calls.length + 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reported encryption review is scoped, local and ephemeral', (
    tester,
  ) async {
    final a = _samplePair().items.first;
    final b = _samplePair().items.last;
    final disputedTime = DateTime.utc(2026, 12, 6);
    final disputedEpoch = disputedTime.microsecondsSinceEpoch;
    final browser = _Browser()
      ..snapshotRows = PbsSnapshotRows(
        items: [
          a,
          b,
          (
            time: disputedTime,
            protected: null,
            verification: PbsVerification.unrecognized,
            reportedSizeBytes: null,
          ),
        ],
        truncated: true,
        disputedEpochMicros: {disputedEpoch},
        reportedContents: {
          disputedEpoch: PbsSnapshotContents.fromReported([
            {
              'filename': 'VIRTUAL-DISPUTED.fidx',
              'size': 10,
              'crypt-mode': 'encrypt',
            },
          ]),
          a.time.microsecondsSinceEpoch: PbsSnapshotContents.fromReported([
            {
              'filename': 'VIRTUAL-ARCHIVE.fidx',
              'size': 0,
              'crypt-mode': 'encrypt',
            },
            {'filename': 'other.didx'},
          ]),
          b.time.microsecondsSinceEpoch: PbsSnapshotContents.fromReported([
            {
              'filename': 'index.json.blob',
              'size': 10,
              'crypt-mode': 'sign-only',
            },
            {
              'filename': 'VIRTUAL-CONFIG.blob',
              'size': 0,
              'crypt-mode': 'none',
            },
          ]),
        },
      );
    await _openRecoveryPoints(tester, browser);
    final calls = List.of(browser.calls);
    const list = 'pbs-snapshots';
    final review = find.byKey(const Key('pbs-open-encryption-review'));
    await _bring(tester, review, list);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('1 loaded snapshot reports encryption.'), findsOneWidget);
    expect(
      find.text('1 loaded snapshot has uncertain entry evidence.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('ambiguous or unusable timestamps: 1'),
      findsOneWidget,
    );
    expect(
      find.text('Partial snapshot list. Other snapshots may be missing.'),
      findsOneWidget,
    );
    final encrypted = find.byKey(const Key('pbs-encryption-filter-encrypted'));
    await _bring(tester, encrypted, list);
    final staleFilter = tester.widget<ChoiceChip>(encrypted).onSelected!;
    await tester.tap(encrypted);
    await tester.pumpAndSettle();
    final aRow = find.byKey(
      ValueKey('pbs-inspect-snapshot-${a.time.microsecondsSinceEpoch}'),
    );
    final bRow = find.byKey(
      ValueKey('pbs-inspect-snapshot-${b.time.microsecondsSinceEpoch}'),
    );
    await _bring(tester, aRow, list);
    expect(aRow, findsOneWidget);
    expect(bRow, findsNothing);
    expect(find.textContaining('2026-12-06 00:00'), findsNothing);
    final reading = find.text('Reported encrypted entries: 1');
    await _bring(tester, reading, list);
    expect(reading, findsOneWidget);
    expect(find.textContaining('VIRTUAL-'), findsNothing);
    expect(browser.calls, calls);
    final dateFilter = find.byKey(const Key('pbs-filter'));
    await _near(tester, dateFilter, list, -170);
    await tester.enterText(dateFilter, '2026-12-05');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final noMatch = find.text('No matches in the loaded results.');
    await _bring(tester, noMatch, list);
    expect(noMatch, findsOneWidget);
    expect(browser.calls, calls);

    final reload = find.byKey(const Key('pbs-reload'));
    await _near(tester, reload, list, -180);
    final pending = browser.pendingSnapshots = Completer<PbsSnapshotRows>();
    await tester.tap(reload);
    await tester.pump();
    staleFilter(true);
    await tester.pump();
    expect(review, findsNothing);
    expect(reading, findsNothing);
    pending.complete(PbsSnapshotRows(items: [a, b]));
    await tester.pumpAndSettle();
    staleFilter(true);
    await tester.pumpAndSettle();
    expect(reading, findsNothing);
    expect(find.text('Close encryption review'), findsNothing);
    await _bring(tester, review, list);
    final staleOpen = tester.widget<OutlinedButton>(review).onPressed!;
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('0 loaded snapshots report encryption.'), findsOneWidget);
    expect(
      find.text('2 loaded snapshots have uncertain entry evidence.'),
      findsOneWidget,
    );

    // A popup cover with no intervening frame still severs the exact session.
    final previousRoute = tester.element(review);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      showGeneralDialog<void>(
        context: previousRoute,
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => const SizedBox(),
      ),
    );
    navigator.pop();
    staleOpen();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
    expect(review, findsNothing);
    expect(reading, findsNothing);
    expect(browser.closed, isTrue);
    expect(browser.calls, [...calls, calls.last]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PBS inputs are reachable in the first ordinary phone viewport', (
    tester,
  ) async {
    final browser = _Browser();
    await _mount(tester, browser, size: const Size(412, 860), textScale: 1);
    for (final key in [
      'pbs-address',
      'pbs-token',
      'pbs-secret',
      'pbs-connect',
    ]) {
      expect(find.byKey(Key(key)).hitTestable(), findsOneWidget);
    }
    expect(browser.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('Watch Brief PBS in ${brightness.name} at 320dp/200%', (
      tester,
    ) async {
      final browser = _Browser();
      await _mount(tester, browser, brightness: brightness);
      expect(find.text('PBS / CONNECTION'), findsOneWidget);
      expect(browser.calls, isEmpty);
      await _fill(tester);
      await tester.pumpAndSettle();
      expect(find.text('PBS / READ ONLY'), findsOneWidget);
      final row = find.widgetWithText(ListTile, 'lab-vault');
      await _bring(tester, row, 'pbs-stores');
      expect(find.ancestor(of: row, matching: find.byType(Card)), findsNothing);
      expect(browser.calls, ['open']);
      expect(find.textContaining('example-secret'), findsNothing);
      await tester.tap(find.byKey(const Key('pbs-disconnect')));
      await tester.pumpAndSettle();
      expect(find.text('PBS / CONNECTION'), findsOneWidget);
      expect(find.text('lab-vault'), findsNothing);
      expect(browser.closed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'expand the only selected-scope snapshot locally; stale reload gesture cannot reopen it',
    (tester) async {
      final time = _latePoint.microsecondsSinceEpoch;
      final browser = _Browser()
        ..snapshotRows = PbsSnapshotRows(
          items: [_samplePair().items.first],
          reportedContents: {
            time: PbsSnapshotContents.fromReported([
              {'filename': 'PRIVATE.fidx', 'size': 0},
              {'filename': 'dir/SECRET', 'crypt-mode': 'SECRET'},
            ]),
          },
        );
      await _openRecoveryPoints(tester, browser);
      final calls = List.of(browser.calls);
      final button = find.byKey(ValueKey('pbs-inspect-snapshot-$time'));
      await _bring(tester, button, 'pbs-snapshots');
      final stale = tester.widget<ListTile>(button).onTap!;
      await tester.tap(button);
      await tester.pumpAndSettle();
      await _bring(tester, find.text('Fixed indexes: 1'), 'pbs-snapshots');
      expect(
        find.text('Entries with a reported size: 1 of 1.'),
        findsOneWidget,
      );
      expect(
        find.text('Unusable or repeated entries omitted: 1.'),
        findsOneWidget,
      );
      expect(find.textContaining('PRIVATE'), findsNothing);
      expect(find.textContaining('SECRET'), findsNothing);
      expect(find.text('Select to compare'), findsNothing);
      expect(browser.calls, calls);
      final reload = find.byKey(const Key('pbs-reload'));
      final pending = browser.pendingSnapshots = Completer<PbsSnapshotRows>();
      await _near(tester, reload, 'pbs-snapshots', -180);
      await tester.tap(reload);
      await tester.pump();
      stale();
      await tester.pump();
      expect(find.text('Reported contents'), findsNothing);
      pending.complete(PbsSnapshotRows(items: [_samplePair().items.first]));
      await tester.pumpAndSettle();
      stale();
      await tester.pumpAndSettle();
      expect(find.text('Reported contents'), findsNothing);
      await _bring(tester, button, 'pbs-snapshots');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        find.text('PBS did not report a file list for this snapshot.'),
        findsOneWidget,
      );
      expect(browser.calls.length, calls.length + 1);
      expect(tester.takeException(), isNull);
    },
  );
  Future<void> openWeek(WidgetTester tester, _Browser browser) async {
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
    expect(browser.calls, ['open', 'namespace/lab-vault']);
    final action = find.byKey(const Key('pbs-usage-history'));
    await _bring(tester, action, 'pbs-namespaces');
    await tester.tap(action);
  }

  testWidgets('week usage history is an explicit selected-store action', (
    tester,
  ) async {
    final browser = _Browser();
    await openWeek(tester, browser);
    await tester.pumpAndSettle();
    expect(browser.calls, ['open', 'namespace/lab-vault', 'history/lab-vault']);
    const list = 'pbs-usageHistory';
    for (final text in [
      'Returned rows without usable unique measurements: 1',
      'Usable observations: 3',
      'First observed: 0 B · 1970-01-01 00:00:00 UTC',
      'Last observed: 3.0 KiB · 1970-01-02 00:00:00 UTC',
      '1970-01-02: 3.0 KiB to 3.0 KiB · 1 observation',
      '1970-01-01: 0 B to 2.0 KiB · 2 observations',
    ]) {
      await _bring(tester, find.text(text), list);
      expect(find.text(text).hitTestable(), findsOneWidget);
    }
    browser.historyFailure = const PbsFailure(PbsFailureKind.denied);
    final reload = find.byKey(const Key('pbs-reload'));
    await _near(tester, reload, list, -180);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(
      find.text('This PBS token cannot read the selected item.'),
      findsOneWidget,
    );
    expect(find.text('Daily observed ranges'), findsNothing);
    expect(browser.calls.where((v) => v.startsWith('history/')), hasLength(2));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'week usage chart places only observed UTC ranges, with accessible exact text',
    (tester) async {
      int epoch(int month, int day, [int h = 0, int m = 0]) =>
          DateTime.utc(
            month == 12 ? 2025 : 2026,
            month,
            day,
            h,
            m,
          ).millisecondsSinceEpoch ~/
          1000;
      final browser = _Browser()
        ..history = PbsUsageHistory.fromRows([
          {'time': epoch(1, 8, 0, 5), 'used': 4},
          {'time': epoch(1, 4), 'used': 0},
          {'time': epoch(1, 4, 0, 30), 'used': 0},
          {'time': epoch(1, 2), 'total': 42},
          {'time': epoch(12, 31, 23, 50), 'used': 0.5},
          {'time': epoch(12, 31, 23, 55), 'used': 2.5},
        ], store: 'lab-vault');
      await openWeek(tester, browser);
      await tester.pumpAndSettle();
      const list = 'pbs-usageHistory';
      Finder mark(String iso) => find.byKey(ValueKey('pbs-usage-mark-$iso'));
      final lastYear = mark('2025-12-31');
      await _bring(tester, lastYear, list);
      expect(find.text('Scale, left to right: 0 B to 4 B.'), findsOneWidget);
      void Function(Canvas) drawing(Finder target) {
        final painter = tester.widget<CustomPaint>(target).painter!;
        return (canvas) => painter.paint(canvas, const Size(106, 16));
      }

      expect(
        drawing(lastYear),
        paints..line(p1: const Offset(15.5, 8), p2: const Offset(65.5, 8)),
      );
      final zero = mark('2026-01-04');
      await _bring(tester, zero, list);
      expect(drawing(zero), paints..circle(x: 3, y: 8, radius: 3));
      expect(
        find.bySemanticsLabel(
          RegExp('No usable observations on 2026-01-01, 2026-01-02'),
        ),
        findsOneWidget,
      );
      final last = mark('2026-01-08');
      await _bring(tester, last, list);
      expect(drawing(last), paints..circle(x: 103, y: 8, radius: 3));
      final weekTable = find.ancestor(of: last, matching: find.byType(Table));
      expect(tester.widget<Table>(weekTable).children, hasLength(9));
      expect(mark('2026-01-02'), findsNothing);
      final details = find.text('In bytes: 0.5 to 2.5 B');
      await _bring(tester, details, list);
      expect(
        tester.getSemantics(details).label,
        contains('In bytes: 0.5 to 2.5 B'),
      );
      expect(tester.getSemantics(details).label, contains('2025-12-31'));
      expect(browser.calls, [
        'open',
        'namespace/lab-vault',
        'history/lab-vault',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
  for (final background in [false, true]) {
    testWidgets(
      'late week history is discarded on ${background ? "background" : "Back"}',
      (tester) async {
        final pending = Completer<PbsUsageHistory>();
        final browser = _Browser()..pendingHistory = pending;
        await openWeek(tester, browser);
        await tester.pump();
        if (background) {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
            await tester.pump();
          }
        } else {
          await tester.binding.handlePopRoute();
        }
        pending.complete(
          PbsUsageHistory.fromRows([
            {'time': 0, 'used': 2, 'total': 3},
          ], store: 'lab-vault'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Daily observed ranges'), findsNothing);
        expect(browser.closed, background);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'week history distinguishes empty response and one zero measurement; old navigation controls cannot cross levels',
    (tester) async {
      final browser = _Browser()
        ..history = PbsUsageHistory.fromRows([], store: 'lab-vault');
      await openWeek(tester, browser);
      await tester.pumpAndSettle();
      const list = 'pbs-usageHistory';
      final absent = find.text(
        'No usable filesystem usage observations were reported.',
      );
      await _bring(tester, absent, list);
      expect(absent.hitTestable(), findsOneWidget);
      final reload = find.byKey(const Key('pbs-reload'));
      await _near(tester, reload, list, -180);
      browser.history = PbsUsageHistory.fromRows([
        {'time': 0, 'used': 0.0, 'total': 100},
      ], store: 'lab-vault');
      await tester.tap(reload);
      await tester.pumpAndSettle();
      final zero = find.text('First observed: 0 B · 1970-01-01 00:00:00 UTC');
      await _bring(tester, zero, list);
      expect(zero.hitTestable(), findsOneWidget);
      expect(find.textContaining('Last observed:'), findsNothing);
      final only = find.byKey(const ValueKey('pbs-usage-mark-1970-01-01'));
      await _bring(tester, only, list);
      final painter = tester.widget<CustomPaint>(only).painter!;
      expect(
        (Canvas canvas) => painter.paint(canvas, const Size(106, 16)),
        paints..circle(x: 3, y: 8, radius: 3),
      );
      expect(find.text('All reported averages are 0 B.'), findsOneWidget);
      await _near(tester, reload, list, -180);
      final stale = tester.widget<TextButton>(reload).onPressed!;
      final staleUp = tester
          .widget<OutlinedButton>(find.byKey(const Key('pbs-up')))
          .onPressed!;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final calls = [...browser.calls];
      stale();
      staleUp();
      await tester.pumpAndSettle();
      expect(browser.calls, calls);
      expect(tester.takeException(), isNull);
    },
  );
  _pairedRecoveryPointTests();
  _incidentTimeTests();
  Future<void> openMetrics(WidgetTester tester, _Browser browser) async {
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    await _bring(tester, find.text('lab-vault'), 'pbs-stores');
    await tester.tap(find.text('lab-vault'));
    await tester.pumpAndSettle();
    expect(browser.calls, ['open', 'namespace/lab-vault']);
    final read = find.byKey(const Key('pbs-storage-metrics'));
    await _bring(tester, read, 'pbs-namespaces');
    await tester.tap(read);
  }

  testWidgets(
    'explicit storage metrics separate cache capacity from S3 activity at large text',
    (tester) async {
      final browser = _Browser();
      await openMetrics(tester, browser);
      await tester.pumpAndSettle();
      const list = 'pbs-storageMetrics';
      for (final label in [
        'Local cache filesystem',
        'Available: 2.0 KiB',
        'S3 activity counters',
        'Downloaded: 1.0 KiB',
        'DELETE requests: 1',
      ]) {
        final target = find.text(label);
        await _bring(tester, target, list);
        expect(target.hitTestable(), findsOneWidget);
      }
      expect(browser.calls, [
        'open',
        'namespace/lab-vault',
        'metrics/lab-vault',
      ]);
      Future<void> reload() async {
        final button = find.byKey(const Key('pbs-reload'));
        await tester.scrollUntilVisible(
          button.hitTestable(),
          -180,
          scrollable: _scroll(list),
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      browser.metrics = (
        backend: PbsStorageBackend.filesystem,
        capacity: null,
        traffic: null,
      );
      await reload();
      await _bring(tester, find.text('Filesystem capacity unavailable.'), list);
      expect(find.textContaining('Available: 0 B'), findsNothing);
      expect(find.text('S3 activity counters'), findsNothing);
      browser.metricsFailure = const PbsFailure(PbsFailureKind.denied);
      await reload();
      expect(
        find.text('This PBS token cannot read the selected item.'),
        findsOneWidget,
      );
      expect(browser.closed, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  for (final background in [false, true]) {
    testWidgets(
      'late storage metrics cannot survive ${background ? "background" : "Back"}',
      (tester) async {
        final pending = Completer<PbsStorageMetrics>();
        final browser = _Browser()..pendingMetrics = pending;
        await openMetrics(tester, browser);
        await tester.pump();
        expect(browser.calls.last, 'metrics/lab-vault');
        if (background) {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
            await tester.pump();
          }
        } else {
          await tester.binding.handlePopRoute();
        }
        pending.complete(browser.metrics);
        await tester.pumpAndSettle();
        expect(find.text('Local cache filesystem'), findsNothing);
        expect(browser.closed, background);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'PBS preset save, use and forget are local at 320dp and 200% text',
    (tester) async {
      final browser = _Browser();
      final storage = _PresetStorage();
      final presets = PbsPresetRepository(storage);
      await _mount(tester, browser, presets: presets);
      expect(_value(tester, 'pbs-address'), isEmpty);
      await _formInput(tester, 'pbs-address', 'https://[2001:db8::7]:443/');
      await _formInput(tester, 'pbs-token', 'audit@pbs!private');
      await _formInput(tester, 'pbs-secret', 'private-typed-secret');

      final show = find.byKey(const Key('pbs-preset-add'));
      await tester.drag(
        find.byKey(const Key('pbs-connect-list')),
        const Offset(0, 1200),
      );
      await _bring(tester, show, 'pbs-connect-list');
      await tester.tap(show.hitTestable());
      await tester.pumpAndSettle();
      await _formInput(tester, 'pbs-preset-label', 'Cold backups');
      final save = find.byKey(const Key('pbs-preset-save'));
      await _bring(tester, save, 'pbs-connect-list');
      await tester.tap(save.hitTestable());
      await tester.pumpAndSettle();
      expect(browser.calls, isEmpty);
      expect(storage.saved, contains('https://[2001:db8::7]:443'));
      expect(storage.saved, isNot(contains('audit@pbs')));
      expect(storage.saved, isNot(contains('private-typed-secret')));

      await _startOfPbsForm(tester);
      final use = find.byKey(const ValueKey('pbs-preset-use-0'));
      await _bring(tester, use, 'pbs-connect-list');
      await tester.tap(use.hitTestable());
      await tester.pumpAndSettle();
      expect(browser.calls, isEmpty);
      final token = find.byKey(const Key('pbs-token'));
      await _bring(tester, token, 'pbs-connect-list');
      expect(_value(tester, 'pbs-token'), isEmpty);
      final secret = find.byKey(const Key('pbs-secret'));
      await _bring(tester, secret, 'pbs-connect-list');
      expect(_value(tester, 'pbs-secret'), isEmpty);
      await _startOfPbsForm(tester);
      final address = find.byKey(const Key('pbs-address'));
      await _bring(tester, address, 'pbs-connect-list');
      expect(_value(tester, 'pbs-address'), 'https://[2001:db8::7]:443');

      await _startOfPbsForm(tester);
      final forget = find.byKey(const ValueKey('pbs-preset-remove-0'));
      await _bring(tester, forget, 'pbs-connect-list');
      await tester.tap(forget.hitTestable());
      await tester.pumpAndSettle();
      expect(presets.snapshot.presets, isEmpty);
      expect(browser.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stale PBS Connect cannot send a typed token after an origin edit',
    (tester) async {
      final browser = _Browser();
      final storage = _PresetStorage();
      final presets = PbsPresetRepository(storage);
      await presets.save(
        PbsEndpointPreset.create(
          address: 'original.invalid:443',
          label: 'Source PBS',
        ),
        expected: presets.snapshot,
        isCurrent: () => true,
      );
      final origins = <Uri>[];
      await _mount(
        tester,
        browser,
        presets: presets,
        onConnect: (connection) => origins.add(connection.origin),
      );
      final use = find.byKey(const ValueKey('pbs-preset-use-0'));
      await _bring(tester, use, 'pbs-connect-list');
      await tester.tap(use.hitTestable());
      await tester.pumpAndSettle();
      await _formInput(tester, 'pbs-token', 'audit@pbs!old');
      await _formInput(tester, 'pbs-secret', 'old-private');
      final connect = find.byKey(const Key('pbs-connect'));
      await _bring(tester, connect, 'pbs-connect-list');
      final staleConnect = tester.widget<FilledButton>(connect).onPressed!;

      await _startOfPbsForm(tester);
      await _formInput(tester, 'pbs-address', 'alias.invalid:443');
      await _bring(
        tester,
        find.byKey(const Key('pbs-token')),
        'pbs-connect-list',
      );
      expect(_value(tester, 'pbs-token'), isEmpty);
      await _bring(
        tester,
        find.byKey(const Key('pbs-secret')),
        'pbs-connect-list',
      );
      expect(_value(tester, 'pbs-secret'), isEmpty);
      await _startOfPbsForm(tester);
      await _bring(tester, use, 'pbs-connect-list');
      await tester.tap(use.hitTestable());
      await tester.pumpAndSettle();
      await _formInput(tester, 'pbs-token', 'audit@pbs!new');
      await _formInput(tester, 'pbs-secret', 'new-private');
      staleConnect();
      await tester.pumpAndSettle();
      expect(origins, isEmpty);
      expect(browser.calls, isEmpty);
      await _bring(tester, connect, 'pbs-connect-list');
      await tester.tap(connect.hitTestable());
      await tester.pumpAndSettle();
      expect(origins.single.host, 'original.invalid');
      expect(origins.single.port, 443);
      expect(browser.calls, ['open']);
      expect(storage.saved, isNot(contains('private')));
      expect(tester.takeException(), isNull);
    },
  );

  for (final pendingConnect in [false, true]) {
    testWidgets(
      'same-frame PBS cover retires the exact session: pending=$pendingConnect',
      (tester) async {
        final browser = _Browser()..pendingOpen = Completer<_Session>();
        final presets = PbsPresetRepository(_PresetStorage());
        await _mount(tester, browser, presets: presets);
        await _formInput(tester, 'pbs-address', 'covered.invalid');
        await _formInput(tester, 'pbs-token', 'audit@pbs!covered');
        await _formInput(tester, 'pbs-secret', 'covered-private');
        final connect = find.byKey(const Key('pbs-connect'));
        await _bring(tester, connect, 'pbs-connect-list');
        final staleConnect = tester.widget<FilledButton>(connect).onPressed!;
        if (pendingConnect) {
          staleConnect();
          await tester.pump();
          expect(browser.calls, ['open']);
        }
        final previousRoute = tester.element(connect);
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        // Popup routes do not provide a Material page secondary animation.
        // No pump or dependency rebuild between covering and uncovering.
        unawaited(
          showGeneralDialog<void>(
            context: previousRoute,
            transitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => const SizedBox(),
          ),
        );
        navigator.pop();
        if (!pendingConnect) staleConnect();
        browser.pendingOpen!.complete((
          version: '4.2',
          stores: const PbsRows(items: ['late-secret-store']),
        ));
        await tester.pumpAndSettle();
        expect(browser.calls, pendingConnect ? ['open'] : isEmpty);
        if (pendingConnect) expect(browser.closed, isTrue);
        expect(find.text('late-secret-store'), findsNothing);
        await _startOfPbsForm(tester);
        await _bring(
          tester,
          find.byKey(const Key('pbs-address')),
          'pbs-connect-list',
        );
        expect(_value(tester, 'pbs-address'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final exit in ['cover', 'background', 'stay']) {
    testWidgets('PBS preset late acknowledgment stays scoped: $exit', (
      tester,
    ) async {
      final browser = _Browser();
      final storage = _PresetStorage()..pendingWrite = Completer<bool>();
      final presets = PbsPresetRepository(storage);
      await _mount(tester, browser, presets: presets);
      await _formInput(tester, 'pbs-address', 'private-preset.invalid');
      final show = find.byKey(const Key('pbs-preset-add'));
      await _bring(tester, show, 'pbs-connect-list');
      await tester.tap(show.hitTestable());
      await tester.pumpAndSettle();
      await _formInput(tester, 'pbs-preset-label', 'Pending label');
      final save = find.byKey(const Key('pbs-preset-save'));
      await _bring(tester, save, 'pbs-connect-list');
      await tester.tap(save.hitTestable());
      await tester.pumpAndSettle();
      expect(storage.writes, 1);
      expect(presets.snapshot.presets, isEmpty);

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      if (exit == 'cover') {
        unawaited(
          navigator.push<void>(
            MaterialPageRoute(
              builder: (_) => const Scaffold(body: Text('Cover PBS')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Cover PBS'), findsOneWidget);
      } else if (exit == 'background') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pumpAndSettle();
      }
      storage.pendingWrite!.complete(false);
      await tester.pumpAndSettle();
      if (exit == 'cover') {
        navigator.pop();
      } else if (exit == 'background') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpAndSettle();

      final unconfirmed = find.textContaining('Could not confirm the change');
      if (exit == 'stay') {
        expect(unconfirmed, findsOneWidget);
      } else {
        expect(unconfirmed, findsNothing);
        await _startOfPbsForm(tester);
        await _bring(
          tester,
          find.byKey(const Key('pbs-address')),
          'pbs-connect-list',
        );
        expect(_value(tester, 'pbs-address'), isEmpty);
        expect(find.text('Pending label'), findsNothing);
      }
      expect(browser.calls, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'sync jobs show local scope, directions and discard late reload',
    (tester) async {
      const report = (
        outcome: PbsJobOutcome.notReported,
        endedAt: null,
        nextAt: null,
        incomplete: false,
      );
      final browser = _Browser()
        ..syncRows = const PbsRows(
          items: [
            (
              id: 'nightly-copy',
              namespace: 'tenant/books',
              direction: PbsSyncDirection.push,
              report: report,
            ),
            (
              id: 'uncertain',
              namespace: '',
              direction: PbsSyncDirection.unconfirmed,
              report: report,
            ),
            (
              id: 'pulling',
              namespace: '',
              direction: PbsSyncDirection.pull,
              report: report,
            ),
          ],
        );
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      final store = find.text('lab-vault');
      await _bring(tester, store, 'pbs-stores');
      await tester.tap(store);
      await tester.pumpAndSettle();
      expect(browser.calls, ['open', 'namespace/lab-vault']);
      final open = find.byKey(const Key('pbs-sync-jobs'));
      await _bring(tester, open, 'pbs-namespaces');
      await tester.tap(open);
      await tester.pumpAndSettle();
      const list = 'pbs-syncJobs';
      await _bring(
        tester,
        find.textContaining('does not confirm which backups were copied'),
        list,
      );
      for (final subtitle in [
        'Push from this datastore',
        'Direction not confirmed',
        'Pull into this datastore',
      ]) {
        await _bring(tester, find.textContaining(subtitle), list);
      }
      expect(browser.calls, ['open', 'namespace/lab-vault', 'sync/lab-vault']);
      final pending = Completer<PbsRows<PbsSyncJob>>();
      browser.pendingSync = pending;
      final reload = find.byKey(const Key('pbs-reload'));
      await tester.scrollUntilVisible(
        reload.hitTestable(),
        -160,
        scrollable: _scroll(list),
      );
      await tester.tap(reload);
      await tester.pump();
      expect(find.text('nightly-copy'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      pending.complete(browser.syncRows);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-namespaces')), findsOneWidget);
      expect(find.text('nightly-copy'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final boundary in [
    'reload',
    'denied',
    'back',
    'cover',
    'background',
    'filter',
    'changed namespace',
  ]) {
    testWidgets('sync follow-up is one manual reload only: $boundary', (
      tester,
    ) async {
      const list = 'pbs-syncJobs';
      PbsSyncJob row(String id, int hour) => (
        id: id,
        namespace: 'tenant/books',
        direction: PbsSyncDirection.push,
        report: (
          outcome: PbsJobOutcome.completed,
          endedAt: DateTime.utc(2023, 3, 1, hour),
          nextAt: null,
          incomplete: false,
        ),
      );
      final before = PbsRows(items: [row('sync-one', 1), row('sync-two', 2)]);
      final after = PbsRows(items: [row('sync-one', 3), row('sync-two', 2)]);
      final browser = _Browser()..syncRows = before;
      await _mount(
        tester,
        browser,
        size: const Size(480, 1150),
        textScale: 1.2,
      );
      await _fill(tester);
      await tester.pumpAndSettle();
      await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
      await _tapPbsRow(tester, 'Read sync jobs', 'pbs-namespaces');
      final select = find.byKey(const Key('pbs-sync-follow-sync-one'));
      final reload = find.byKey(const Key('pbs-reload'));
      final result = find.byKey(const Key('pbs-sync-follow-result'));
      final armed = find.textContaining('Marked for the next Reload:');
      await _bring(tester, select, list);
      final oldSelect = tester.widget<TextButton>(select).onPressed!;
      await tester.tap(select);
      await tester.pumpAndSettle();
      oldSelect();
      await tester.pumpAndSettle();
      await _near(tester, armed, list, -200);
      expect(browser.calls, ['open', 'namespace/lab-vault', 'sync/lab-vault']);

      if (boundary == 'filter') {
        final filter = find.byKey(const Key('pbs-filter'));
        await _bring(tester, filter, list);
        await tester.enterText(filter, 'sync-two');
        await tester.pumpAndSettle();
        await tester.enterText(filter, '');
        await tester.pumpAndSettle();
        oldSelect();
      }
      final pending = Completer<PbsRows<PbsSyncJob>>();
      browser.pendingSync = pending;
      await _near(tester, reload, list, -200);
      final oldReload = tester.widget<TextButton>(reload).onPressed!;
      await tester.tap(reload);
      oldReload();
      oldSelect();
      await tester.pump();
      expect(result, findsNothing);
      expect(armed, findsNothing);
      expect(browser.calls.where((c) => c == 'sync/lab-vault'), hasLength(2));
      if (boundary == 'back') {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      } else if (boundary == 'cover') {
        final context = tester.element(reload);
        final nav = Navigator.of(context);
        unawaited(
          showGeneralDialog<void>(
            context: context,
            transitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => const SizedBox(),
          ),
        );
        nav.pop();
      } else if (boundary == 'background') {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      if (boundary == 'denied') {
        pending.completeError(const PbsFailure(PbsFailureKind.denied));
      } else {
        pending.complete(
          boundary == 'changed namespace'
              ? PbsRows(
                  items: [
                    (
                      id: after.items.first.id,
                      direction: after.items.first.direction,
                      namespace: 'other',
                      report: after.items.first.report,
                    ),
                  ],
                )
              : after,
        );
      }
      await tester.pumpAndSettle();
      oldReload();
      oldSelect();
      await tester.pumpAndSettle();
      if (boundary == 'reload') {
        await _bring(tester, result, list);
        expect(
          find.descendant(
            of: result,
            matching: find.text('Later reported completion time'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: result,
            matching: find.textContaining('2023-03-01 01:00:00 UTC'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: result,
            matching: find.textContaining('2023-03-01 03:00:00 UTC'),
          ),
          findsOneWidget,
        );
      } else {
        expect(result, findsNothing);
      }
      if (boundary == 'changed namespace') {
        await _bring(
          tester,
          find.textContaining('Cannot compare these reads'),
          list,
        );
      }
      if (boundary == 'denied' ||
          boundary == 'reload' ||
          boundary == 'changed namespace' ||
          boundary == 'filter') {
        if (boundary == 'denied') {
          expect(
            find.text('This PBS token cannot read the selected item.'),
            findsOneWidget,
          );
        }
        browser.pendingSync = null;
        browser.syncRows = after;
        await _near(tester, reload, list, -200);
        await tester.tap(reload);
        await tester.pumpAndSettle();
        expect(result, findsNothing);
        expect(armed, findsNothing);
        expect(browser.calls.where((c) => c == 'sync/lab-vault'), hasLength(3));
      } else {
        expect(browser.calls.where((c) => c == 'sync/lab-vault'), hasLength(2));
        expect(
          find.byKey(
            Key(boundary == 'back' ? 'pbs-namespaces' : 'pbs-connect-list'),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'sync follow-up keeps the marked row on page two for one Reload',
    (tester) async {
      const list = 'pbs-syncJobs';
      final browser = _Browser()
        ..syncRows = PbsRows(
          items: [
            for (var n = 1; n <= 41; n++)
              (
                id: 'job-$n',
                namespace: '',
                direction: PbsSyncDirection.pull,
                report: (
                  outcome: PbsJobOutcome.completed,
                  endedAt: DateTime.utc(2023, 3, 1),
                  nextAt: null,
                  incomplete: false,
                ),
              ),
          ],
        );
      await _mount(tester, browser, size: const Size(480, 1150), textScale: 1);
      await _fill(tester);
      await tester.pumpAndSettle();
      await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
      await _tapPbsRow(tester, 'Read sync jobs', 'pbs-namespaces');
      final more = find.text('Show more');
      await _near(tester, more, list, 790);
      await tester.tap(more);
      await tester.pumpAndSettle();
      final mark = find.byKey(const Key('pbs-sync-follow-job-41'));
      await _near(tester, mark, list, 450);
      await tester.tap(mark);
      await tester.pumpAndSettle();
      final reload = find.byKey(const Key('pbs-reload'));
      await _near(tester, reload, list, -790);
      expect(
        find.textContaining('Marked for the next Reload: job-41'),
        findsOneWidget,
      );
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(browser.calls.where((c) => c == 'sync/lab-vault'), hasLength(2));
      expect(find.textContaining('Cannot compare these reads'), findsNothing);
      final result = find.byKey(const Key('pbs-sync-follow-result'));
      expect(result, findsOneWidget);
      expect(
        find.descendant(
          of: result,
          matching: find.text('Same reported completion time'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining('Job: job-41'),
        ),
        findsOneWidget,
      );
      await _near(tester, reload, list, -300);
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(result, findsNothing);
      await _near(tester, more, list, 790);
      expect(mark, findsNothing);
      expect(browser.calls.where((c) => c == 'sync/lab-vault'), hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  for (final parent in ['aliased datastore', 'incomplete namespace list']) {
    testWidgets('sync follow-up withholds selection after $parent', (
      tester,
    ) async {
      final browser = _Browser()
        ..syncRows = PbsRows(
          items: [
            (
              id: 'sync-one',
              namespace: 'tenant',
              direction: PbsSyncDirection.pull,
              report: (
                outcome: PbsJobOutcome.warnings,
                endedAt: DateTime.utc(2023, 4, 3),
                nextAt: null,
                incomplete: false,
              ),
            ),
          ],
        );
      if (parent == 'aliased datastore') {
        browser.stores = const PbsRows(items: ['lab-vault', 'LAB-VAULT']);
      } else {
        browser.namespaceRows = const PbsRows(items: ['tenant'], malformed: 1);
      }
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
      await _tapPbsRow(tester, 'Read sync jobs', 'pbs-namespaces');
      await _bring(tester, find.text('sync-one'), 'pbs-syncJobs');
      expect(find.byKey(const Key('pbs-sync-follow-sync-one')), findsNothing);
      expect(browser.calls, ['open', 'namespace/lab-vault', 'sync/lab-vault']);
      expect(tester.takeException(), isNull);
    });
  }
  for (final (view, list, action) in [
    ('pbs-verification-jobs', 'pbs-verificationJobs', 'verify'),
    ('pbs-prune-jobs', 'pbs-pruneJobs', 'prune'),
    ('pbs-sync-jobs', 'pbs-syncJobs', 'sync'),
  ]) {
    testWidgets('$action jobs filter by last reported outcome without reads', (
      tester,
    ) async {
      PbsJobReport report(PbsJobOutcome outcome) => (
        outcome: outcome,
        endedAt: outcome == PbsJobOutcome.notReported
            ? null
            : DateTime.utc(2026),
        nextAt: null,
        incomplete: outcome == PbsJobOutcome.unrecognized,
      );
      final jobs = <PbsVerificationJob>[
        for (var i = 0; i < 40; i++)
          (
            id: 'routine-$i',
            namespace: '',
            report: report(PbsJobOutcome.completed),
          ),
        for (final outcome in PbsJobOutcome.values.skip(1))
          (
            id: 'sample-${outcome.name}',
            namespace: 'team/cold',
            report: report(outcome),
          ),
        (
          id: 'other-team',
          namespace: 'team/warm',
          report: report(PbsJobOutcome.warnings),
        ),
      ];
      final browser = _Browser();
      final respond = browser.respondWithJobs;

      respond(jobs, partial: true);
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      final store = find.text('lab-vault');
      await _bring(tester, store, 'pbs-stores');
      await tester.tap(store);
      await tester.pumpAndSettle();
      Future<void> openJobs() async {
        final open = find.byKey(Key(view));
        await _bring(tester, open, 'pbs-namespaces');
        await tester.tap(open);
        await tester.pumpAndSettle();
      }

      await openJobs();
      final control = find.byKey(const Key('pbs-job-outcome-filter'));
      await _bring(tester, control, list);
      final query = find.byKey(const Key('pbs-filter'));
      Future<void> backTo(Finder target) async {
        await tester.scrollUntilVisible(
          target.hitTestable(),
          -160,
          scrollable: _scroll(list),
        );
        await tester.pumpAndSettle();
      }

      Future<void> choose(String name) async {
        await backTo(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
        final item = find.byKey(ValueKey('pbs-job-outcome-$name'));
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      final reads = browser.calls.toList();
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-job-outcome-all')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-job-outcome-all')), findsNothing);
      expect(browser.calls, reads);
      expect(browser.closed, isFalse);
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-job-outcome-all')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-job-outcome-all')), findsNothing);
      expect(control, findsOneWidget);
      expect(browser.calls, reads);
      for (final (state, summary) in [
        ('warnings', 'Completed with warnings'),
        ('other', 'Other result reported'),
        ('notReported', 'Not reported'),
        ('unrecognized', 'Could not be confirmed'),
      ]) {
        await choose(state);
        final target = find.text('sample-$state');
        await _bring(tester, target, list);
        expect(find.textContaining('Last result: $summary'), findsWidgets);
        expect(find.text('routine-0'), findsNothing);
        expect(find.text('Show more'), findsNothing);
      }
      await choose('warnings');
      await backTo(query);
      await tester.enterText(query, ' TEAM/COLD ');
      await tester.pumpAndSettle();
      await _bring(tester, find.text('sample-warnings'), list);
      expect(find.text('other-team'), findsNothing);
      await backTo(query);
      await tester.enterText(query, 'missing');
      await tester.pumpAndSettle();
      await _bring(
        tester,
        find.text('No matches in the loaded results.'),
        list,
      );
      await backTo(find.textContaining('Some response rows were omitted'));
      expect(browser.calls, reads);

      // On a refreshed result, counts and rows must come only from the
      // new response. Keep the user's local choice until they leave.
      final reload = find.byKey(const Key('pbs-reload'));
      await backTo(reload);
      respond([jobs.first]);
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await _bring(tester, query, list);
      await tester.enterText(query, '');
      await tester.pumpAndSettle();
      await _bring(
        tester,
        find.text('No matches in the loaded results.'),
        list,
      );
      expect(find.text('sample-warnings'), findsNothing);
      expect(
        find.textContaining('Some response rows were omitted'),
        findsNothing,
      );
      await choose('all');
      await _bring(tester, find.text('routine-0'), list);
      expect(browser.calls.length, reads.length + 1);

      // The same job browser opened again starts without an outcome filter.
      respond(jobs);
      await backTo(reload);
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await _bring(tester, control, list);
      await choose('unrecognized');
      await backTo(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
      final oldChoice = find.ancestor(
        of: find.byKey(const ValueKey('pbs-job-outcome-warnings')),
        matching: find.byType(MenuItemButton),
      );
      final obsoleteSelect = tester
          .widget<MenuItemButton>(oldChoice)
          .onPressed!;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await openJobs();
      obsoleteSelect();
      await tester.pumpAndSettle();
      await _bring(tester, find.text('routine-0'), list);
      expect(find.text('sample-unrecognized'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$action job filters search loaded namespaces, not summaries', (
      tester,
    ) async {
      const PbsJobReport report = (
        outcome: PbsJobOutcome.completed,
        endedAt: null,
        nextAt: null,
        incomplete: false,
      );
      final jobs = [
        (id: 'root-job', namespace: '', report: report),
        for (var i = 0; i < 40; i++)
          (id: 'daily-$i', namespace: 'team/books', report: report),
        (id: 'opaque-job', namespace: 'team/archive', report: report),
      ];
      final browser = _Browser()..respondWithJobs(jobs, partial: true);
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      await _bring(tester, find.text('lab-vault'), 'pbs-stores');
      await tester.tap(find.text('lab-vault'));
      await tester.pumpAndSettle();
      final open = find.byKey(Key(view));
      await _bring(tester, open, 'pbs-namespaces');
      await tester.tap(open);
      await tester.pumpAndSettle();

      final filter = find.byKey(const Key('pbs-filter'));
      Future<void> query(String text) async {
        await tester.scrollUntilVisible(
          filter.hitTestable(),
          -160,
          scrollable: _scroll(list),
        );
        await tester.enterText(filter, text);
        await tester.pumpAndSettle();
      }

      await _bring(tester, filter, list);
      final target = find.text('opaque-job');
      expect(target, findsNothing);
      await query('  TEAM/ARCHIVE  ');
      expect(find.text('No matches in the loaded results.'), findsNothing);
      final partial = find.textContaining('Some response rows were omitted');
      await tester.scrollUntilVisible(
        partial.hitTestable(),
        -160,
        scrollable: _scroll(list),
      );
      expect(partial.hitTestable(), findsOneWidget);
      await _bring(tester, target, list);
      expect(target.hitTestable(), findsOneWidget);

      await query('completed');
      final noMatches = find.text('No matches in the loaded results.');
      await _bring(tester, noMatches, list);
      expect(target, findsNothing);

      await query('Root namespace');
      await _bring(tester, find.text('root-job'), list);
      expect(find.text('root-job').hitTestable(), findsOneWidget);
      await query('daily-3');
      final byId = find.widgetWithText(ListTile, 'daily-3');
      await _bring(tester, byId, list);
      expect(byId.hitTestable(), findsOneWidget);
      expect(browser.calls, [
        'open',
        'namespace/lab-vault',
        '$action/lab-vault',
      ]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'prune view is explicit and disabled jobs only show history at large text',
    (tester) async {
      final browser = _Browser()
        ..pruneRows = PbsRows(
          items: [
            (
              id: 'weekly-prune',
              namespace: 'team/archive',
              scheduling: PbsPruneScheduling.disabled,
              rules: PbsPruneRules.fromRow({
                'keep-daily': 9,
                'keep-weekly': 0,
                'keep-monthly': 'raw-secret',
                'max-depth': 0,
              }, namespace: 'team/archive'),
              report: (
                outcome: PbsJobOutcome.completed,
                endedAt: DateTime.utc(2026, 12, 1, 12),
                nextAt: null,
                incomplete: false,
              ),
            ),
          ],
        );
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      await _bring(tester, find.text('lab-vault'), 'pbs-stores');
      await tester.tap(find.text('lab-vault'));
      await tester.pumpAndSettle();
      expect(browser.calls, ['open', 'namespace/lab-vault']);

      final view = find.byKey(const Key('pbs-prune-jobs'));
      await _bring(tester, view, 'pbs-namespaces');
      await tester.tap(view);
      await tester.pumpAndSettle();
      const list = 'pbs-pruneJobs';
      final disclaimer = find.textContaining(
        'does not predict which snapshots',
      );
      await _bring(tester, disclaimer, list);
      final job = find.text('weekly-prune');
      await _bring(tester, job, list);
      expect(
        find.textContaining('Configured namespace: team/archive'),
        findsOneWidget,
      );
      expect(find.textContaining('Scheduling: Disabled'), findsOneWidget);
      final rules = find.text('Inspect retention rules');
      await _bring(tester, rules, list);
      final stale = tester
          .widget<TextButton>(
            find.ancestor(of: rules, matching: find.byType(TextButton)),
          )
          .onPressed!;
      await tester.tap(rules);
      await tester.pumpAndSettle();
      expect(find.text('Last: Not reported'), findsOneWidget);
      expect(find.text('Daily: 9'), findsOneWidget);
      expect(
        find.text('Weekly: Reported 0 (outside valid range)'),
        findsOneWidget,
      );
      expect(find.text('Monthly: Could not confirm'), findsOneWidget);
      expect(
        find.text('Additional namespace levels: 0 (starting namespace only)'),
        findsOneWidget,
      );
      expect(find.textContaining('raw-secret'), findsNothing);
      expect(tester.takeException(), isNull);

      expect(find.textContaining('2026-12-01 12:00:00 UTC'), findsOneWidget);
      expect(find.textContaining('Next time reported by PBS'), findsNothing);
      expect(browser.calls, ['open', 'namespace/lab-vault', 'prune/lab-vault']);

      final reload = find.byKey(const Key('pbs-reload'));
      await tester.scrollUntilVisible(
        reload.hitTestable(),
        -160,
        scrollable: _scroll(list),
      );
      browser.pruneFailure = const PbsFailure(PbsFailureKind.denied);
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(job, findsNothing);
      expect(
        find.text('This PBS token cannot read the selected item.'),
        findsOneWidget,
      );
      stale();
      await tester.pumpAndSettle();
      expect(find.text('Daily: 9'), findsNothing);
      expect(browser.closed, isFalse);

      browser.pruneFailure = null;
      final original = browser.pruneRows.items.single;
      browser.pruneRows = PbsRows(
        items: [
          (
            id: original.id,
            namespace: original.namespace,
            report: original.report,
            scheduling: original.scheduling,
            rules: PbsPruneRules.fromRow({
              'keep-daily': 12,
            }, namespace: original.namespace),
          ),
        ],
      );
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await _bring(tester, rules, list);
      stale();
      await tester.pumpAndSettle();
      expect(find.text('Daily: 9'), findsNothing);
      expect(find.text('Daily: 12'), findsNothing);
      await tester.tap(rules);
      await tester.pumpAndSettle();
      expect(find.text('Daily: 12'), findsOneWidget);
      expect(browser.calls.where((c) => c == 'prune/lab-vault').length, 3);
      expect(tester.takeException(), isNull);
    },
  );

  for (final cover in [false, true]) {
    testWidgets(
      'two prune policies are local-only and retire on ${cover ? 'same-frame cover' : 'permission loss'}',
      (tester) async {
        PbsPruneJob job(String id, String ns, Map<String, Object?> raw) => (
          id: id,
          namespace: ns,
          scheduling: PbsPruneScheduling.unconfirmed,
          rules: PbsPruneRules.fromRow(raw, namespace: ns),
          report: (
            outcome: PbsJobOutcome.notReported,
            endedAt: null,
            nextAt: null,
            incomplete: false,
          ),
        );
        final a = job('alpha-prune', '', {
          'keep-last': 3,
          'keep-daily': 0,
          'schedule': 'private-schedule',
          'max-depth': 0,
        });
        final b = job('bravo-prune', 'tenant', {
          'keep-last': 6,
          'disable': true,
          'max-depth': 0,
        });
        final c = job('charlie-prune', '', {'keep-last': 9});
        final browser = _Browser()..pruneRows = PbsRows(items: [a, b, c]);
        await _mount(tester, browser);
        await _fill(tester);
        await tester.pumpAndSettle();
        await _tapPbsRow(tester, 'lab-vault', 'pbs-stores');
        final openJobs = find.byKey(const Key('pbs-prune-jobs'));
        await _bring(tester, openJobs, 'pbs-namespaces');
        await tester.tap(openJobs);
        await tester.pumpAndSettle();
        const list = 'pbs-pruneJobs';
        final open = find.byKey(const Key('pbs-policy-pair-open'));
        await _bring(tester, open, list);
        await tester.tap(open);
        await tester.pumpAndSettle();
        final result = find.byKey(const Key('pbs-policy-pair-result'));
        expect(result, findsNothing);
        Future<VoidCallback> select(String side, String id) async {
          final picker = find.byKey(ValueKey('pbs-policy-picker-$side'));
          await _bring(tester, picker, list);
          await tester.tap(picker);
          await tester.pumpAndSettle();
          if (side == 'B') {
            final duplicate = find.byKey(const Key('pbs-policy-B-alpha-prune'));
            expect(tester.widget<MenuItemButton>(duplicate).onPressed, isNull);
          }
          final choice = find.byKey(ValueKey('pbs-policy-$side-$id'));
          final callback = tester.widget<MenuItemButton>(choice).onPressed!;
          await tester.ensureVisible(choice);
          await tester.tap(choice);
          await tester.pumpAndSettle();
          return callback;
        }

        final firstPicker = find.byKey(const Key('pbs-policy-picker-A'));
        await _bring(tester, firstPicker, list);
        await tester.tap(firstPicker);
        await tester.pumpAndSettle();
        final staleItem = tester
            .widget<MenuItemButton>(
              find.byKey(const Key('pbs-policy-A-bravo-prune')),
            )
            .onPressed!;
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pbs-policy-A-bravo-prune')), findsNothing);
        staleItem();
        await tester.pumpAndSettle();
        expect(find.text('Job A: Choose job'), findsOneWidget);
        final oldFirst = await select('A', a.id);
        expect(result, findsNothing);
        final oldSecond = await select('B', b.id);
        expect(result, findsOneWidget);
        Finder inside(String text) =>
            find.descendant(of: result, matching: find.text(text));
        expect(inside('Namespace anchor: Root namespace'), findsOneWidget);
        expect(inside('Namespace anchor: tenant'), findsOneWidget);
        expect(inside('Schedule: Reported, not validated'), findsOneWidget);
        expect(inside('Enable status: Disabled'), findsOneWidget);
        expect(
          inside('Last: Different reported values\nA: 3\nB: 6'),
          findsOneWidget,
        );
        expect(
          inside(
            'Daily: Not comparable\nA: Reported 0 (outside valid range)\nB: Not reported',
          ),
          findsOneWidget,
        );
        expect(
          inside(
            'Additional namespace levels: Not compared across different namespace anchors\nA: 0 (starting namespace only)\nB: 0 (starting namespace only)',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('private-schedule'), findsNothing);
        expect(browser.calls, [
          'open',
          'namespace/lab-vault',
          'prune/lab-vault',
        ]);
        if (!cover) {
          final callsBeforeBack = List<String>.of(browser.calls);
          for (final side in ['A', 'B']) {
            final picker = find.byKey(ValueKey('pbs-policy-picker-$side'));
            await _near(tester, picker, list, -160);
            await tester.tap(picker);
            await tester.pumpAndSettle();
            final choice = find.byKey(ValueKey('pbs-policy-$side-${c.id}'));
            final dismissed = tester.widget<MenuItemButton>(choice).onPressed!;
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(choice, findsNothing);
            expect(find.byKey(const ValueKey(list)), findsOneWidget);
            expect(browser.calls, callsBeforeBack);
            dismissed();
            await tester.pumpAndSettle();
            expect(inside('Job A: ${a.id}'), findsOneWidget);
            expect(inside('Job B: ${b.id}'), findsOneWidget);

            await tester.tap(picker);
            await tester.pumpAndSettle();
            expect(choice, findsOneWidget);
            dismissed();
            await tester.pumpAndSettle();
            expect(choice, findsOneWidget);
            expect(inside('Job A: ${a.id}'), findsOneWidget);
            expect(inside('Job B: ${b.id}'), findsOneWidget);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(choice, findsNothing);
            expect(browser.calls, callsBeforeBack);
          }
        }
        expect(tester.takeException(), isNull);
        if (cover) {
          final context = tester.element(result);
          final nav = Navigator.of(context);
          unawaited(
            showGeneralDialog<void>(
              context: context,
              transitionDuration: Duration.zero,
              pageBuilder: (_, _, _) => const SizedBox(),
            ),
          );
          nav.pop();
          oldFirst();
          oldSecond();
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
          expect(browser.closed, isTrue);
          expect(browser.calls.length, 3);
        } else {
          final reload = find.byKey(const Key('pbs-reload'));
          await _near(tester, reload, list, -180);
          browser.pruneFailure = const PbsFailure(PbsFailureKind.denied);
          await tester.tap(reload);
          oldFirst();
          oldSecond();
          await tester.pumpAndSettle();
          expect(
            find.text('This PBS token cannot read the selected item.'),
            findsOneWidget,
          );
          browser.pruneFailure = null;
          browser.pruneRows = PbsRows(items: [a, b], truncated: true);
          await tester.tap(reload);
          await tester.pumpAndSettle();
          oldFirst();
          oldSecond();
          await tester.pumpAndSettle();
          final incomplete = find.textContaining(
            'Policy comparison unavailable',
          );
          await _bring(tester, incomplete, list);
          expect(incomplete, findsOneWidget);
          expect(open, findsNothing);
          expect(browser.calls.length, 5);
        }
        expect(result, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a configured prune schedule is not evidence of a next run', (
    tester,
  ) async {
    final browser = _Browser()
      ..pruneRows = const PbsRows(
        items: [
          (
            id: 'schedule-without-next',
            namespace: '',
            scheduling: PbsPruneScheduling.enabled,
            rules: PbsPruneRules.notReported,
            report: (
              outcome: PbsJobOutcome.notReported,
              endedAt: null,
              nextAt: null,
              incomplete: false,
            ),
          ),
        ],
      );
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    await _bring(tester, find.text('lab-vault'), 'pbs-stores');
    await tester.tap(find.text('lab-vault'));
    await tester.pumpAndSettle();
    final view = find.byKey(const Key('pbs-prune-jobs'));
    await _bring(tester, view, 'pbs-namespaces');
    await tester.tap(view);
    await tester.pumpAndSettle();
    await _bring(tester, find.text('schedule-without-next'), 'pbs-pruneJobs');

    expect(
      find.textContaining('Scheduling: Configured, not validated'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Next time reported by PBS: Not reported'),
      findsOneWidget,
    );
    expect(find.textContaining('Scheduling: Enabled'), findsNothing);
  });

  testWidgets('a late prune job reply is discarded after Back', (tester) async {
    final pending = Completer<PbsRows<PbsPruneJob>>();
    final browser = _Browser()..pendingPrune = pending;
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    await _bring(tester, find.text('lab-vault'), 'pbs-stores');
    await tester.tap(find.text('lab-vault'));
    await tester.pumpAndSettle();
    final view = find.byKey(const Key('pbs-prune-jobs'));
    await _bring(tester, view, 'pbs-namespaces');
    await tester.tap(view);
    await tester.pump();
    expect(browser.calls.last, 'prune/lab-vault');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    pending.complete(
      const PbsRows(
        items: [
          (
            id: 'late-prune',
            namespace: '',
            scheduling: PbsPruneScheduling.enabled,
            rules: PbsPruneRules.notReported,
            report: (
              outcome: PbsJobOutcome.notReported,
              endedAt: null,
              nextAt: null,
              incomplete: false,
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(browser.cancellations, 1);
    expect(browser.calls.last, 'namespace/lab-vault');
    expect(find.text('late-prune'), findsNothing);
    expect(browser.closed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('verification jobs at 320dp are explicit scoped summaries', (
    tester,
  ) async {
    final browser = _Browser()
      ..verifyRows = PbsRows(
        items: [
          (
            id: 'weekly-job',
            namespace: 'team/archive',
            report: (
              outcome: PbsJobOutcome.completed,
              endedAt: DateTime.utc(2026, 12, 1, 12),
              nextAt: DateTime.utc(2026, 12, 8, 12),
              incomplete: false,
            ),
          ),
        ],
      );
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    await _bring(tester, find.text('lab-vault'), 'pbs-stores');
    await tester.tap(find.text('lab-vault'));
    await tester.pumpAndSettle();
    expect(browser.calls, ['open', 'namespace/lab-vault']);
    final view = find.byKey(const Key('pbs-verification-jobs'));
    await _bring(tester, view, 'pbs-namespaces');
    await tester.tap(view);
    await tester.pumpAndSettle();
    const list = 'pbs-verificationJobs';
    final disclaimer = find.textContaining(
      'does not verify any particular snapshot',
    );
    await _bring(tester, disclaimer, list);
    final job = find.text('weekly-job');
    await _bring(tester, job, list);
    expect(
      find.textContaining('Configured namespace: team/archive'),
      findsOneWidget,
    );
    expect(find.textContaining('2026-12-01 12:00:00 UTC'), findsOneWidget);
    expect(find.textContaining('2026-12-08 12:00:00 UTC'), findsOneWidget);
    expect(browser.calls, ['open', 'namespace/lab-vault', 'verify/lab-vault']);

    final reload = find.byKey(const Key('pbs-reload'));
    Future<void> reloadStatus() async {
      await tester.scrollUntilVisible(
        reload.hitTestable(),
        -160,
        scrollable: _scroll(list),
      );
      await tester.tap(reload);
      await tester.pumpAndSettle();
    }

    browser.verifyRows = const PbsRows(items: [], malformed: 1);
    await reloadStatus();
    expect(job, findsNothing);
    final incomplete = find.text(
      'No usable verification jobs in this response.',
    );
    await _bring(tester, incomplete, list);
    expect(incomplete.hitTestable(), findsOneWidget);
    final empty = find.text('No verification jobs visible to this token.');
    expect(empty, findsNothing);

    browser.verifyRows = const PbsRows(items: []);
    await reloadStatus();
    await _bring(tester, empty, list);
    expect(empty.hitTestable(), findsOneWidget);
    browser.verifyFailure = const PbsFailure(PbsFailureKind.denied);
    await reloadStatus();
    expect(
      find.text('This PBS token cannot read the selected item.'),
      findsOneWidget,
    );
    expect(browser.closed, isFalse);

    browser.verifyFailure = const PbsFailure(PbsFailureKind.authentication);
    await reloadStatus();
    expect(browser.closed, isTrue);
    expect(find.byKey(const Key('pbs-address')), findsOneWidget);
    expect(find.text('Datastore: lab-vault'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Back cancels verification status without bringing late job rows back',
    (tester) async {
      final pending = Completer<PbsRows<PbsVerificationJob>>();
      final browser = _Browser()..pendingVerify = pending;
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      await _bring(tester, find.text('lab-vault'), 'pbs-stores');
      await tester.tap(find.text('lab-vault'));
      await tester.pumpAndSettle();
      final view = find.byKey(const Key('pbs-verification-jobs'));
      await _bring(tester, view, 'pbs-namespaces');
      await tester.tap(view);
      await tester.pump();
      expect(browser.calls.last, 'verify/lab-vault');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(browser.cancellations, 1);
      expect(browser.calls.last, 'namespace/lab-vault');
      pending.complete(
        const PbsRows(
          items: [
            (
              id: 'late-job',
              namespace: '',
              report: (
                outcome: PbsJobOutcome.notReported,
                endedAt: null,
                nextAt: null,
                incomplete: false,
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('late-job'), findsNothing);
      expect(find.byKey(const ValueKey('pbs-namespaces')), findsOneWidget);
      expect(browser.closed, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('GC is explicit and denial stays scoped to the datastore view', (
    tester,
  ) async {
    final browser = _Browser();
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    final vault = find.text('lab-vault');
    await _bring(tester, vault, 'pbs-stores');
    await tester.tap(vault);
    await tester.pumpAndSettle();
    expect(browser.calls, ['open', 'namespace/lab-vault']);
    final view = find.byKey(const Key('pbs-gc-status'));
    await _bring(tester, view, 'pbs-namespaces');
    await tester.tap(view);
    await tester.pumpAndSettle();

    final disclaimer = find.textContaining('does not verify backups');
    await _bring(tester, disclaimer, 'pbs-garbageCollection');
    expect(disclaimer.hitTestable(), findsOneWidget);
    final warning = find.text('Last result: Completed with warnings');
    await _bring(tester, warning, 'pbs-garbageCollection');
    expect(find.textContaining('2026-05-01 12:00:00 UTC'), findsOneWidget);
    expect(find.textContaining('2026-05-08 12:00:00 UTC'), findsOneWidget);
    expect(browser.calls, ['open', 'namespace/lab-vault', 'gc/lab-vault']);

    final reload = find.byKey(const Key('pbs-reload'));
    await tester.scrollUntilVisible(
      reload.hitTestable(),
      -150,
      scrollable: _scroll('pbs-garbageCollection'),
    );
    browser.gcFailure = const PbsFailure(PbsFailureKind.denied);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(
      find.text('This PBS token cannot read the selected item.'),
      findsOneWidget,
    );
    expect(browser.closed, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final namespace = find.text('tenant/books');
    await _bring(tester, namespace, 'pbs-namespaces');
    expect(namespace.hitTestable(), findsOneWidget);
    expect(browser.calls.last, 'namespace/lab-vault');
    browser.gcFailure = const PbsFailure(PbsFailureKind.authentication);
    await tester.scrollUntilVisible(
      view.hitTestable(),
      -150,
      scrollable: _scroll('pbs-namespaces'),
    );
    await tester.tap(view);
    await tester.pumpAndSettle();
    expect(browser.closed, isTrue);
    expect(find.byKey(const Key('pbs-address')), findsOneWidget);
    expect(find.text('Datastore: lab-vault'), findsNothing);
    expect(warning, findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final background in [false, true]) {
    testWidgets(
      'pending GC status is discarded on ${background ? 'background' : 'Back'}',
      (tester) async {
        final delayed = Completer<PbsGarbageCollectionStatus>();
        final browser = _Browser()..gcStatus = delayed;
        await _mount(tester, browser);
        await _fill(tester);
        await tester.pumpAndSettle();
        await _bring(tester, find.text('lab-vault'), 'pbs-stores');
        await tester.tap(find.text('lab-vault'));
        await tester.pumpAndSettle();
        final view = find.byKey(const Key('pbs-gc-status'));
        await _bring(tester, view, 'pbs-namespaces');
        await tester.tap(view);
        await tester.pump();
        expect(browser.calls.last, 'gc/lab-vault');

        if (background) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        delayed.complete((
          endedAt: DateTime.utc(2026, 5, 10),
          nextAt: null,
          outcome: PbsJobOutcome.completed,
          incomplete: false,
        ));
        await tester.pumpAndSettle();
        expect(find.textContaining('Last result'), findsNothing);
        expect(browser.closed, background);
        expect(browser.cancellations, background ? 0 : 1);
        expect(tester.takeException(), isNull);
        if (background) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      },
    );
  }

  testWidgets(
    'snapshot reports filter all loaded rows locally, not job health',
    (tester) async {
      final browser = _Browser();
      final response = browser.pendingSnapshots = Completer<PbsSnapshotRows>();
      response.complete(
        PbsSnapshotRows(
          truncated: true,
          items: [
            for (var i = 0; i < 43; i++)
              (
                time: DateTime.utc(2026, 3, 1).add(Duration(days: i)),
                protected: false,
                reportedSizeBytes: null,
                verification: i < 40
                    ? PbsVerification.passed
                    : PbsVerification.values[i - 39],
              ),
          ],
        ),
      );
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      for (final (label, list) in [
        ('lab-vault', 'pbs-stores'),
        ('tenant/books', 'pbs-namespaces'),
        ('ct/101', 'pbs-groups'),
      ]) {
        final row = find.text(label);
        await _bring(tester, row, list);
        await tester.tap(row);
        await tester.pumpAndSettle();
      }
      final initial = browser.calls.toList();
      final states = find.byKey(const Key('pbs-verification-filter'));
      await _bring(tester, states, 'pbs-snapshots');
      Future<void> choose(String name) async {
        await tester.scrollUntilVisible(
          states.hitTestable(),
          -150,
          scrollable: _scroll('pbs-snapshots'),
        );
        await tester.tap(states);
        await tester.pumpAndSettle();
        final option = find.byKey(ValueKey('pbs-verification-$name'));
        await tester.ensureVisible(option);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      for (final (state, title) in [
        ('failed', '2026-04-10 00:00:00 UTC'),
        ('notReported', '2026-04-11 00:00:00 UTC'),
        ('unrecognized', '2026-04-12 00:00:00 UTC'),
      ]) {
        await choose(state);
        final match = find.text(title);
        await _bring(tester, match, 'pbs-snapshots');
        expect(match.hitTestable(), findsOneWidget);
        expect(find.text('Show more'), findsNothing);
        expect(find.textContaining('Verification: passed'), findsNothing);
      }
      final filter = find.byKey(const Key('pbs-filter'));
      await tester.scrollUntilVisible(
        filter.hitTestable(),
        -160,
        scrollable: _scroll('pbs-snapshots'),
      );
      await tester.enterText(filter, '2026-04-10');
      await tester.pumpAndSettle();
      expect(find.text('No matches in the loaded results.'), findsOneWidget);
      expect(browser.calls, initial);
      final reload = find.byKey(const Key('pbs-reload'));
      await tester.scrollUntilVisible(
        reload.hitTestable(),
        -150,
        scrollable: _scroll('pbs-snapshots'),
      );
      expect(
        find.textContaining('Some response rows were omitted'),
        findsOneWidget,
      );
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await _bring(tester, states, 'pbs-snapshots');
      expect(find.text('No matches in the loaded results.'), findsOneWidget);
      await choose('all');
      final restored = find.text('2026-04-10 00:00:00 UTC');
      await _bring(tester, restored, 'pbs-snapshots');
      expect(restored.hitTestable(), findsOneWidget);
      expect(browser.calls.length, initial.length + 1);
      await choose('failed');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final group = find.text('ct/101');
      await _bring(tester, group, 'pbs-groups');
      await tester.tap(group);
      await tester.pumpAndSettle();
      await _bring(
        tester,
        find.text('2026-03-01 00:00:00 UTC'),
        'pbs-snapshots',
      );
      expect(find.text('2026-04-10 00:00:00 UTC'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('browses only selected PBS paths at 320dp and 200% text', (
    tester,
  ) async {
    final browser = _Browser();
    await _mount(tester, browser);
    expect(browser.calls, isEmpty);
    await _fill(tester);
    await tester.pumpAndSettle();
    for (final (label, list) in [
      ('lab-vault', 'pbs-stores'),
      ('tenant/books', 'pbs-namespaces'),
      ('ct/101', 'pbs-groups'),
    ]) {
      final row = find.text(label);
      await _bring(tester, row, list);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }
    final snapshot = find.text('2026-12-05 12:00:00 UTC');
    await _bring(tester, snapshot, 'pbs-snapshots');
    expect(snapshot.hitTestable(), findsOneWidget);
    expect(
      find.text('Verification: passed\nProtected\nReported size: 2.0 GiB'),
      findsOneWidget,
    );
    final caveat = find.textContaining('not a restore test');
    await _near(tester, caveat, 'pbs-snapshots', -150);
    expect(caveat.hitTestable(), findsOneWidget);
    expect(browser.calls, [
      'open',
      'namespace/lab-vault',
      'groups/lab-vault/tenant/books',
      'snapshots/lab-vault/tenant/books/ct/101',
    ]);
    expect(find.text('Root namespace'), findsNothing);

    final up = find.byKey(const Key('pbs-up'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pbs-groups')), findsOneWidget);
    expect(up, findsOneWidget);
    expect(browser.calls.last, 'groups/lab-vault/tenant/books');

    await tester.tap(find.byKey(const Key('pbs-disconnect')));
    await tester.pumpAndSettle();
    expect(browser.closed, isTrue);
    expect(find.text('lab-vault'), findsNothing);
    expect(find.byKey(const Key('pbs-address')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('filters past the visible page without reading PBS again', (
    tester,
  ) async {
    final browser = _Browser()
      ..stores = PbsRows(
        items: [for (var i = 0; i < 61; i++) 'store-$i', 'lab-vault'],
        truncated: true,
      )
      ..namespaceRows = const PbsRows(items: ['tenant/books', 'tenant/images']);
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();

    final filter = find.byKey(const Key('pbs-filter'));
    await _bring(tester, filter, 'pbs-stores');
    expect(find.text('lab-vault'), findsNothing);
    await tester.enterText(filter, '  LAB-VAULT  ');
    await tester.pumpAndSettle();
    final vault = find.text('lab-vault');
    await _bring(tester, vault, 'pbs-stores');
    expect(vault.hitTestable(), findsOneWidget);
    expect(find.text('Show more'), findsNothing);
    expect(browser.calls, ['open']);

    await tester.tap(vault);
    await tester.pumpAndSettle();
    expect(browser.calls, ['open', 'namespace/lab-vault']);
    await _bring(tester, filter, 'pbs-namespaces');
    expect(tester.widget<TextField>(filter).controller!.text, isEmpty);
    await tester.enterText(filter, 'synthetic-miss');
    await tester.pumpAndSettle();
    final noMatches = find.text('No matches in the loaded results.');
    await _bring(tester, noMatches, 'pbs-namespaces');
    expect(noMatches.hitTestable(), findsOneWidget);
    expect(find.textContaining('visible to this token'), findsNothing);
    await tester.tap(find.byTooltip('Clear filter'));
    await tester.pumpAndSettle();
    expect(find.text('tenant/books'), findsOneWidget);

    await tester.enterText(filter, 'session-only');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(browser.closed, isTrue);
    expect(find.text('session-only'), findsNothing);
    expect(filter, findsNothing);
    expect(tester.takeException(), isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets(
    'Back restores the parent filter and expanded page on fresh rows',
    (tester) async {
      final browser = _Browser()
        ..stores = PbsRows(
          items: [for (var i = 0; i < 42; i++) 'store-$i', 'other-vault'],
        );
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();

      final filter = find.byKey(const Key('pbs-filter'));
      await _bring(tester, filter, 'pbs-stores');
      await tester.enterText(filter, 'store-');
      await tester.pumpAndSettle();
      final more = find.text('Show more');
      await _bring(tester, more, 'pbs-stores');
      await tester.tap(more);
      await tester.pumpAndSettle();
      final lastStore = find.text('store-41');
      await _bring(tester, lastStore, 'pbs-stores');
      await tester.tap(lastStore);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-namespaces')), findsOneWidget);

      // The selected store disappeared while the operator read its namespaces.
      // Keep the filter/page, not its old row or an old response.
      browser.stores = PbsRows(
        items: [for (var i = 0; i < 41; i++) 'store-$i', 'other-vault'],
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _bring(tester, filter, 'pbs-stores');
      expect(tester.widget<TextField>(filter).controller!.text, 'store-');
      expect(browser.calls, ['open', 'namespace/store-41', 'open']);
      final lastRemaining = find.text('store-40');
      await _bring(tester, lastRemaining, 'pbs-stores');
      expect(lastRemaining.hitTestable(), findsOneWidget);
      expect(lastStore, findsNothing);
      expect(more, findsNothing);
      expect(find.text('other-vault'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('partial warning survives a filter miss and same-level reload', (
    tester,
  ) async {
    final browser = _Browser()
      ..stores = const PbsRows(
        items: ['lab-vault', 'other-vault'],
        malformed: 1,
      );
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    final filter = find.byKey(const Key('pbs-filter'));
    await _bring(tester, filter, 'pbs-stores');
    await tester.enterText(filter, 'future');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Some response rows were omitted'),
      findsOneWidget,
    );
    expect(find.text('No matches in the loaded results.'), findsOneWidget);
    expect(browser.calls, ['open']);

    browser.stores = const PbsRows(items: ['future-vault']);
    final reload = find.byKey(const Key('pbs-reload'));
    await tester.scrollUntilVisible(
      reload.hitTestable(),
      -160,
      scrollable: _scroll('pbs-stores'),
    );
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(browser.calls, ['open', 'open']);
    expect(tester.widget<TextField>(filter).controller!.text, 'future');
    expect(find.text('future-vault'), findsOneWidget);
    expect(
      find.textContaining('Some response rows were omitted'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final (name, response) in const [
    ('invalid', PbsRows<String>(items: [], malformed: 1)),
    ('truncated', PbsRows<String>(items: [], truncated: true)),
  ]) {
    testWidgets('PBS distinguishes an empty $name response from no access', (
      tester,
    ) async {
      final browser = _Browser()..stores = response;
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      final incomplete = find.text('No usable datastores in this response.');
      final empty = find.text('No datastores visible to this token.');
      await _bring(tester, incomplete, 'pbs-stores');
      expect(incomplete, findsOneWidget);
      expect(empty, findsNothing);

      browser.stores = const PbsRows(items: []);
      final reload = find.byKey(const Key('pbs-reload'));
      await tester.scrollUntilVisible(
        reload.hitTestable(),
        -160,
        scrollable: _scroll('pbs-stores'),
      );
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await _bring(tester, empty, 'pbs-stores');
      expect(incomplete, findsNothing);
      expect(empty, findsOneWidget);
      expect(browser.calls, ['open', 'open']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an old PBS row cannot open under a different parent', (
    tester,
  ) async {
    final browser = _Browser()
      ..stores = const PbsRows(items: ['lab-vault', 'other-vault']);
    await _mount(tester, browser);
    await _fill(tester);
    await tester.pumpAndSettle();
    final lab = find.text('lab-vault');
    await _bring(tester, lab, 'pbs-stores');
    await tester.tap(lab);
    await tester.pumpAndSettle();

    final oldTile = find.widgetWithText(ListTile, 'tenant/books');
    await _bring(tester, oldTile, 'pbs-namespaces');
    final oldTap = tester.widget<ListTile>(oldTile).onTap!;
    final up = find.byKey(const Key('pbs-up'));
    await tester.scrollUntilVisible(
      up.hitTestable(),
      -150,
      scrollable: _scroll('pbs-namespaces'),
    );
    await tester.tap(up);
    await tester.pumpAndSettle();

    browser.namespaceRows = const PbsRows(items: ['new/current']);
    final other = find.text('other-vault');
    await _bring(tester, other, 'pbs-stores');
    await tester.tap(other);
    await tester.pumpAndSettle();
    final current = find.widgetWithText(ListTile, 'new/current');
    await _bring(tester, current, 'pbs-namespaces');
    final prior = browser.calls.toList();
    oldTap();
    await tester.pumpAndSettle();
    expect(browser.calls, prior);
    expect(find.text('new/current'), findsOneWidget);

    await tester.tap(current.hitTestable());
    await tester.pumpAndSettle();
    expect(browser.calls.last, 'groups/other-vault/new/current');
    expect(tester.takeException(), isNull);
  });

  for (final systemBack in [true, false]) {
    final action = systemBack ? 'System Back' : 'Up one level';
    testWidgets('$action supersedes slow PBS snapshots without disconnecting', (
      tester,
    ) async {
      final late = Completer<PbsSnapshotRows>();
      final browser = _Browser()..pendingSnapshots = late;
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pumpAndSettle();
      for (final (label, list) in [
        ('lab-vault', 'pbs-stores'),
        ('tenant/books', 'pbs-namespaces'),
        ('ct/101', 'pbs-groups'),
      ]) {
        final row = find.text(label);
        await _bring(tester, row, list);
        await tester.tap(row);
        if (list != 'pbs-groups') await tester.pumpAndSettle();
      }
      await tester.pump();
      expect(find.byKey(const ValueKey('pbs-snapshots')), findsOneWidget);
      expect(browser.calls.last, 'snapshots/lab-vault/tenant/books/ct/101');
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        final up = find.byKey(const Key('pbs-up'));
        await tester.scrollUntilVisible(
          up.hitTestable(),
          120,
          scrollable: _scroll('pbs-snapshots'),
        );
        await tester.tap(up);
      }
      await tester.pumpAndSettle();
      expect(browser.cancellations, 1);
      expect(browser.closed, isFalse);
      expect(browser.calls, [
        'open',
        'namespace/lab-vault',
        'groups/lab-vault/tenant/books',
        'snapshots/lab-vault/tenant/books/ct/101',
        'groups/lab-vault/tenant/books',
      ]);

      if (systemBack) {
        late.complete(
          PbsSnapshotRows(
            items: [
              (
                time: DateTime.utc(2026, 12, 5),
                protected: true,
                verification: PbsVerification.failed,
                reportedSizeBytes: 4096,
              ),
            ],
          ),
        );
      } else {
        late.completeError(const PbsFailure(PbsFailureKind.unavailable));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pbs-groups')), findsOneWidget);
      await _bring(tester, find.text('ct/101'), 'pbs-groups');
      expect(find.text('ct/101').hitTestable(), findsOneWidget);
      expect(find.text('2026-12-05 00:00:00 UTC'), findsNothing);
      expect(find.textContaining('Verification: failed'), findsNothing);
      expect(find.textContaining('Reported size:'), findsNothing);
      expect(find.textContaining('PBS did not return'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'backgrounding closes a pending connection and discards its rows',
    (tester) async {
      final browser = _Browser()..pendingOpen = Completer<_Session>();
      await _mount(tester, browser);
      await _fill(tester);
      await tester.pump();
      expect(browser.calls, ['open']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(browser.closed, isTrue);
      browser.pendingOpen!.complete((
        version: '4.2',
        stores: const PbsRows(items: ['late-private-store']),
      ));
      await tester.pumpAndSettle();
      expect(find.text('late-private-store'), findsNothing);
      expect(find.byKey(const Key('pbs-connect-list')), findsOneWidget);
      expect(find.text('pbs.invalid'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await _startOfPbsForm(tester);
      for (final key in ['pbs-address', 'pbs-token', 'pbs-secret']) {
        await _bring(tester, find.byKey(Key(key)), 'pbs-connect-list');
        expect(_value(tester, key), isEmpty);
      }
      expect(browser.calls, ['open']);
      expect(tester.takeException(), isNull);
    },
  );
}
