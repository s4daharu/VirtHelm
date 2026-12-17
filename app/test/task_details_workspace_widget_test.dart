import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/task_details_page.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'lab',
  name: 'Preview lab',
  endpoint: 'https://example.invalid',
);

class _EmptyVault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _LogController extends AppController {
  _LogController(ProfileRepository repository) : super(repository: repository);

  final reads = <({String upid, int start})>[];
  final replies = <Completer<TaskInspection?>>[];

  int inspectionEpoch = 0;
  int foregroundEpoch = 0;
  bool foreground = true;

  void changeForeground(bool visible) {
    foreground = visible;
    foregroundEpoch++;
    notifyListeners();
  }

  @override
  ForegroundReadSession? get taskInspectionSession =>
      active == null || !foreground
      ? null
      : (
          foregroundEpoch: foregroundEpoch,
          connection: (
            profileId: active!.id,
            generation: connectionGeneration,
            authEpoch: inspectionEpoch,
            networkEpoch: 0,
            configuration: active!,
          ),
        );

  @override
  Future<TaskInspection?> inspectTask({
    required String profileId,
    required int generation,
    required String node,
    required String upid,
    int logStart = 0,
  }) {
    reads.add((upid: upid, start: logStart));
    final reply = Completer<TaskInspection?>();
    replies.add(reply);
    return reply.future;
  }
}

Future<_LogController> _controller() async {
  SharedPreferences.setMockInitialValues({});
  final controller = _LogController(
    ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
  )..active = _profile;
  addTearDown(controller.dispose);
  return controller;
}

Widget _workspace(_LogController controller, String upid, {double scale = 1}) =>
    MaterialApp(
      theme: virthelmTheme(Brightness.dark, highContrast: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: TaskDetailsPage(
        controller: controller,
        entrySession: controller.taskInspectionSession!,
        node: 'pve-lab',
        upid: upid,
        title: 'Backup task',
      ),
    );

TaskInspection _page(int start) => TaskInspection(
  status: const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
  log: TaskLogResult(
    malformedRecords: 0,
    entries: [
      for (var offset = 1; offset <= 100; offset++)
        TaskLogEntry(
          number: start + offset,
          text: 'Log line ${start + offset}',
        ),
    ],
  ),
);

void main() {
  testWidgets('HA migration worker OK only labels request acceptance', (
    tester,
  ) async {
    final controller = await _controller();
    const upid = 'UPID:pve-lab:A:B:C:hamigrate:101:fixture@pve:';
    const historical = RecentServerTask(
      upid: upid,
      node: 'pve-lab',
      operation: 'hamigrate',
      status: 'stopped',
      exitStatus: 'OK',
    );
    controller.serverTasks = const [historical];
    expect(historical.operationLabel, 'HA migration request');
    expect(historical.stateLabel, 'succeeded'); // Worker filter semantics.
    await tester.pumpWidget(_workspace(controller, upid));
    controller.replies.single.complete(_page(0));
    await tester.pumpAndSettle();
    expect(find.text('Request accepted'), findsOneWidget);
    expect(find.text('Succeeded'), findsNothing);
    expect(find.textContaining('does not confirm placement'), findsOneWidget);
    final evidence = find.text('Task evidence');
    await tester.ensureVisible(evidence);
    await tester.tap(evidence);
    await tester.pumpAndSettle();
    expect(
      find.text('Recent server history: Request accepted'),
      findsOneWidget,
    );
  });

  testWidgets(
    'open task route drops stale logs after a same-profile epoch change',
    (tester) async {
      final controller = await _controller();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      final entry = find.textContaining(RegExp(r'Log line 1$'));
      await tester.scrollUntilVisible(
        entry,
        220,
        scrollable: find.descendant(
          of: find.byKey(const Key('task-detail-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(entry.hitTestable(), findsWidgets);

      controller.inspectionEpoch++;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(find.textContaining('Log line'), findsNothing);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('task-detail-refresh')))
            .onPressed,
        isNull,
      );
      expect(controller.reads.length, 1);

      await tester.pumpWidget(_workspace(controller, 'preview-2'));
      expect(controller.reads.length, 2);
      controller.inspectionEpoch++;
      controller.notifyListeners();
      controller.replies.last.complete(_page(100));
      await tester.pumpAndSettle();
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(find.textContaining('Log line'), findsNothing);
      expect(controller.reads.length, 2);
    },
  );

  testWidgets('route mounted after session changes never starts a read', (
    tester,
  ) async {
    final controller = await _controller();
    final pendingRoute = _workspace(controller, 'queued');
    controller.inspectionEpoch++;
    await tester.pumpWidget(pendingRoute);
    await tester.pumpAndSettle();
    expect(find.text('Task details expired.'), findsOneWidget);
    expect(controller.reads, isEmpty);
  });

  testWidgets('task logs stay cleared on resume until the task is reopened', (
    tester,
  ) async {
    final controller = await _controller();
    await tester.pumpWidget(_workspace(controller, 'preview-1'));
    controller.replies.single.complete(
      const TaskInspection(
        log: TaskLogResult(
          malformedRecords: 0,
          entries: [TaskLogEntry(number: 1, text: 'Foreground evidence')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Foreground evidence'), findsOneWidget);

    controller.changeForeground(false);
    await tester.pump();
    expect(find.textContaining('Foreground evidence'), findsNothing);
    controller.changeForeground(true);
    await tester.pumpAndSettle();
    expect(find.text('Task details expired.'), findsOneWidget);
    expect(find.textContaining('Foreground evidence'), findsNothing);
    expect(controller.reads.length, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_workspace(controller, 'preview-1'));
    expect(controller.reads.length, 2);
    controller.replies.last.complete(const TaskInspection());
    await tester.pumpAndSettle();
    expect(find.text('Task details expired.'), findsNothing);
    expect(find.textContaining('Foreground evidence'), findsNothing);
  });

  testWidgets(
    'pager stays in reach at 320dp and 200% text; capped at five pages',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      await tester.pumpWidget(_workspace(controller, 'preview-1', scale: 2));
      expect(controller.reads.map((request) => request.start), [0]);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('task-detail-refresh')))
            .onPressed,
        isNull,
      );
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      final next = find.text('Next 100');
      expect(next.hitTestable(), findsOneWidget);
      expect(find.textContaining('Log line 100'), findsNothing);
      final scroll = find.descendant(
        of: find.byKey(const Key('task-detail-scroll')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.textContaining('Log line 100'),
        360,
        scrollable: scroll,
      );
      expect(next.hitTestable(), findsOneWidget);
      for (final start in [100, 200, 300, 400]) {
        await tester.tap(next);
        await tester.pump();
        expect(controller.reads.last.start, start);
        expect(find.textContaining('Log line 100'), findsNothing);
        controller.replies.last.complete(_page(start));
        await tester.pumpAndSettle();
      }
      expect(controller.reads.map((request) => request.start), [
        0,
        100,
        200,
        300,
        400,
      ]);
      expect(next, findsNothing);
      expect(find.text('Previous 100').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reused detail route resets the log and ignores old pending replies',
    (tester) async {
      final controller = await _controller();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      expect(controller.reads.single.upid, 'preview-1');
      await tester.pumpWidget(_workspace(controller, 'preview-2'));
      expect(controller.reads, [
        (upid: 'preview-1', start: 0),
        (upid: 'preview-2', start: 0),
      ]);
      controller.replies.first.complete(
        const TaskInspection(
          log: TaskLogResult(
            malformedRecords: 0,
            entries: [TaskLogEntry(number: 1, text: 'Obsolete log')],
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Obsolete log'), findsNothing);
      controller.replies.last.complete(_page(0));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNothing);
      final identity = find.byKey(const Key('task-technical-id'));
      await tester.ensureVisible(identity);
      await tester.tap(identity);
      await tester.pumpAndSettle();
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        'preview-2',
      );
      controller.active = null;
      controller.notifyListeners();
      await tester.pump();
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byKey(const Key('task-log-pager')), findsNothing);
      expect(find.text('Task details expired.'), findsOneWidget);
    },
  );
  testWidgets('unreliable log rows do not look like an empty log', (
    tester,
  ) async {
    final controller = await _controller();
    await tester.pumpWidget(_workspace(controller, 'preview-1'));
    controller.replies.single.complete(
      const TaskInspection(
        log: TaskLogResult(malformedRecords: 2, entries: []),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Log page is incomplete'), findsOneWidget);
    expect(
      find.text('No reliable lines were returned for this page.'),
      findsOneWidget,
    );
    expect(find.text('No task log lines available.'), findsNothing);
    expect(controller.reads, [(upid: 'preview-1', start: 0)]);
    await tester.tap(find.byKey(const Key('task-detail-refresh')));
    controller.replies.last.complete(
      const TaskInspection(
        log: TaskLogResult(malformedRecords: 0, entries: []),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Log page is incomplete'), findsNothing);
    expect(find.text('No task log lines available.'), findsOneWidget);
  });

  testWidgets(
    'a failed status read does not hide the available first log page',
    (tester) async {
      final controller = await _controller();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(
        const TaskInspection(
          statusError: 'Task status unavailable in this session.',
          log: TaskLogResult(
            malformedRecords: 0,
            entries: [TaskLogEntry(number: 1, text: 'Available log line')],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Status could not be loaded'), findsOneWidget);
      expect(find.textContaining('Available log line'), findsOneWidget);
      expect(find.byKey(const Key('task-log-pager')), findsNothing);
      await tester.tap(find.byKey(const Key('task-detail-refresh')));
      await tester.pump();
      expect(find.textContaining('Available log line'), findsNothing);
      controller.replies.last.complete(
        const TaskInspection(
          status: ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
          logError: 'Could not read task log.',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Log could not be loaded'), findsOneWidget);
      expect(find.text('Succeeded'), findsOneWidget);
      expect(find.textContaining('Available log line'), findsNothing);
    },
  );

  testWidgets(
    'narrow task details show exact UTC evidence and remove replaced history',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      const upid = 'UPID:pve-lab:A:B:C:qmstart:101:fixture@pve:';
      controller.tasks.add(
        TrackedTask(
          upid: upid,
          node: 'pve-lab',
          title: 'Start VM',
          startedAt: DateTime.parse('2026-12-05T18:00:00+05:30'),
          outcome: OperationOutcome.unknown,
        ),
      );
      controller.serverTasks = [
        RecentServerTask(
          upid: upid,
          node: 'pve-lab',
          operation: 'qmstart',
          status: 'stopped',
          exitStatus: 'OK',
          actor: 'fixture@pve!very-long-token-id-for-narrow-layout',
          startedAt: DateTime.utc(2026, 12, 5, 12, 30, 1),
        ),
      ];
      controller.serverTaskMessage = 'Server task history is incomplete.';
      await tester.pumpWidget(_workspace(controller, upid, scale: 2));
      controller.replies.single.complete(
        const TaskInspection(
          statusError: 'Status read denied.',
          logError: 'Log read denied.',
        ),
      );
      await tester.pumpAndSettle();
      final scroll = find.descendant(
        of: find.byKey(const Key('task-detail-scroll')),
        matching: find.byType(Scrollable),
      );
      final evidence = find.text('Task evidence');
      await tester.scrollUntilVisible(
        evidence.hitTestable(),
        180,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Task evidence'));
      await tester.pumpAndSettle();
      expect(find.text('Tracked in this session: unknown'), findsOneWidget);
      expect(
        find.text('Session recorded: 2026-12-05 12:30:00 UTC'),
        findsOneWidget,
      );
      expect(find.text('Recent server history: succeeded'), findsOneWidget);
      expect(
        find.text('Server start: 2026-12-05 12:30:01 UTC'),
        findsOneWidget,
      );
      expect(find.textContaining('very-long-token-id'), findsOneWidget);
      expect(find.text('Server task history is incomplete.'), findsOneWidget);
      expect(controller.reads.length, 1);

      controller.serverTasks = const [];
      controller.notifyListeners();
      await tester.pump();
      expect(find.textContaining('very-long-token-id'), findsNothing);
      expect(find.text('Recent server history: succeeded'), findsNothing);
      expect(find.text('Tracked in this session: unknown'), findsOneWidget);

      controller.active = null;
      controller.notifyListeners();
      await tester.pump();
      expect(find.byKey(const Key('task-audit-evidence')), findsNothing);
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
