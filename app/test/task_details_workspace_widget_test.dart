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
        profileId: _profile.id,
        generation: controller.connectionGeneration,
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
      expect(find.text('Connection changed.'), findsOneWidget);
    },
  );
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
}
