import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/backup_task_followup.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/ui/backup_task_followup_page.dart';

DateTime _at(int minute) => DateTime.utc(2026, 12, 17, 9, minute);

RecentServerTask _task(
  int index, {
  required String? vmid,
  required String exit,
  int start = 1,
  int end = 2,
}) => RecentServerTask(
  upid:
      'UPID:pve-a:${index.toRadixString(16).padLeft(8, '0')}:00000002:${(_at(start).millisecondsSinceEpoch ~/ 1000).toRadixString(16)}:vzdump:${vmid ?? ''}:private@fixture!private:',
  node: 'pve-a',
  operation: 'vzdump',
  resourceId: vmid,
  status: 'stopped',
  exitStatus: exit,
  startedAt: _at(start),
  endedAt: _at(end),
);

BackupTaskFollowupReport _example() => BackupTaskFollowupReport.fromHistory(
  history: ReadCollection(
    values: [
      _task(1, vmid: '101', exit: 'ERROR: CONFIDENTIAL diagnostic'),
      _task(2, vmid: '101', exit: 'OK', start: 3, end: 4),
      _task(3, vmid: null, exit: 'ERROR: other'),
    ],
    permissionDeniedNodes: 1,
    omittedRecords: 1,
  ),
  observedNodes: const [Node(name: 'pve-a', status: 'online')],
  observedAt: _at(20),
);

class _Scope extends ChangeNotifier {
  bool current = true;
  void retire() {
    current = false;
    notifyListeners();
  }
}

Future<void> _mount(
  WidgetTester tester, {
  required _Scope scope,
  required List<ObservedBackupWorker> opened,
}) async {
  tester.view.physicalSize = const Size(320, 680);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
      onGenerateRoute: (_) => BackupTaskFollowupRoute(
        builder: (_) => BackupTaskFollowupPage(
          report: _example(),
          changes: scope,
          isScopeCurrent: () => scope.current,
          canInspect: (_) => scope.current,
          onInspect: opened.add,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _reach(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder.hitTestable(),
    110,
    scrollable: find.descendant(
      of: find.byKey(const Key('backup-task-followup-list')),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'backup task follow-up is bounded, private, and inspect-only at 320dp/200%',
    (tester) async {
      final opened = <ObservedBackupWorker>[];
      final scope = _Scope();
      addTearDown(scope.dispose);
      await _mount(tester, scope: scope, opened: opened);
      expect(
        find.textContaining('This does not identify scheduled jobs'),
        findsOneWidget,
      );
      expect(opened, isEmpty);

      final later = find.textContaining('Later OK worker observed');
      await _reach(tester, later);
      expect(later, findsOneWidget);
      expect(find.textContaining('CONFIDENTIAL'), findsNothing);
      expect(find.textContaining('private@fixture'), findsNothing);
      final inspect = find.byKey(const ValueKey('backup-followup-open-0'));
      await _reach(tester, inspect);
      await tester.tap(inspect.hitTestable());
      await tester.pumpAndSettle();
      expect(
        opened.single.reference.upid,
        _task(1, vmid: '101', exit: 'x').upid,
      );
      final unattributed = find.text('Workers without an exact VMID');
      await _reach(tester, unattributed);
      expect(unattributed, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'old task follow-up action cannot revive after a same-frame cover or new evidence',
    (tester) async {
      final opened = <ObservedBackupWorker>[];
      final scope = _Scope();
      addTearDown(scope.dispose);
      await _mount(tester, scope: scope, opened: opened);
      final button = find.byKey(const ValueKey('backup-followup-open-0'));
      await _reach(tester, button);
      final old = tester.widget<OutlinedButton>(button).onPressed!;
      final context = tester.element(button);
      final navigation = Navigator.of(context);
      unawaited(
        showGeneralDialog<void>(
          context: context,
          transitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      );
      navigation.pop();
      old();
      await tester.pumpAndSettle();
      expect(opened, isEmpty);

      scope.retire();
      old();
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(
        find.textContaining('Reopen from Backup schedules'),
        findsOneWidget,
      );
      expect(find.textContaining('VMID 101'), findsNothing);
    },
  );
}
