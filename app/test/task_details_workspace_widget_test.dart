import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

Future<_LogController> _knownTaskController() async {
  final controller = await _controller();
  controller.tasks.add(
    TrackedTask(
      node: 'pve-lab',
      upid: 'preview-1',
      title: 'Synthetic worker',
      startedAt: DateTime.utc(2026),
      outcome: OperationOutcome.unknown,
    ),
  );
  return controller;
}

Widget _workspace(
  _LogController controller,
  String upid, {
  double scale = 1,
  Brightness brightness = Brightness.dark,
}) => MaterialApp(
  theme: virthelmTheme(brightness, highContrast: true),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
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

const _handoffTile = Key('task-handoff');
const _handoffText = Key('task-handoff-text');
const _handoffCopy = Key('copy-task-handoff');

List<String> _observeClipboard({
  PlatformException? error,
  Future<void>? acknowledgement,
}) {
  final copies = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copies.add((call.arguments as Map<Object?, Object?>)['text']! as String);
      if (error != null) throw error;
      await acknowledgement;
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copies;
}

Finder _taskContentScroll() => find.descendant(
  of: find.byKey(const Key('task-detail-scroll')),
  matching: find.byType(Scrollable),
);

Future<void> _showTaskHandoff(WidgetTester tester) async {
  final tile = find.text('Task handoff');
  final scroll = _taskContentScroll();
  if (tile.evaluate().isEmpty) {
    final insights = find.text('Task insights');
    await tester.scrollUntilVisible(
      insights.hitTestable(),
      140,
      scrollable: scroll,
    );
    await tester.tap(insights);
    await tester.pumpAndSettle();
  }
  expect(tile, findsOneWidget);
  await tester.scrollUntilVisible(tile.hitTestable(), 140, scrollable: scroll);
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

TaskInspection _cluePage() => const TaskInspection(
  status: ServerTaskStatus(status: 'stopped', exitStatus: 'fixture failure'),
  log: TaskLogResult(
    malformedRecords: 0,
    entries: [
      TaskLogEntry(number: 1, text: 'Fixture context A'),
      TaskLogEntry(number: 2, text: 'TASK ERROR: Permission denied'),
      TaskLogEntry(number: 3, text: 'ERROR: No space left on device'),
      TaskLogEntry(number: 4, text: 'Fixture context B'),
      TaskLogEntry(number: 5, text: 'ERROR: transfer: Permission denied'),
    ],
  ),
);

Future<void> _tapVisible(WidgetTester tester, String title) async {
  final target = find.text(title);
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  if (target.hitTestable().evaluate().isEmpty) {
    final dy = tester.getCenter(target).dy;
    await tester.scrollUntilVisible(
      target.hitTestable(),
      dy < 0 ? -120 : 120,
      scrollable: find
          .ancestor(of: target, matching: find.byType(Scrollable))
          .first,
    );
  }
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'clue review follows matching source lines without reads or implicit copies',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final copies = _observeClipboard();
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1', scale: 2));
      controller.replies.single.complete(_cluePage());
      await tester.pumpAndSettle();
      await _tapVisible(tester, 'Task insights');
      await _tapVisible(tester, 'Review clue lines');
      expect(find.text('Review clue lines'), findsOneWidget);
      expect(find.text('Access or permissions · 2 lines'), findsOneWidget);
      expect(find.text('Storage space · 1 line'), findsOneWidget);
      expect(find.text('TASK ERROR: Permission denied'), findsNothing);
      await _tapVisible(tester, 'Access or permissions · 2 lines');
      expect(find.text('Reported line 2 · clue'), findsOneWidget);
      expect(find.text('Fixture context A'), findsOneWidget);
      expect(find.text('TASK ERROR: Permission denied'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Next clue line'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Next clue line').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Next clue line'));
      await tester.pumpAndSettle();
      expect(find.text('Reported line 5 · clue'), findsOneWidget);
      expect(find.text('Fixture context A'), findsNothing);
      await _tapVisible(tester, 'Storage space · 1 line');
      expect(find.text('Reported line 3 · clue'), findsOneWidget);
      expect(controller.reads, [(upid: 'preview-1', start: 0)]);
      expect(copies, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('clue review retires on same-frame cover and exact owner loss', (
    tester,
  ) async {
    final controller = await _knownTaskController();
    await tester.pumpWidget(_workspace(controller, 'preview-1'));
    controller.replies.single.complete(_cluePage());
    await tester.pumpAndSettle();
    await _tapVisible(tester, 'Task insights');
    await _tapVisible(tester, 'Review clue lines');
    await _tapVisible(tester, 'Access or permissions · 2 lines');
    final nav = Navigator.of(
      tester.element(find.text('Reported line 2 · clue')),
    );
    nav.push<void>(MaterialPageRoute(builder: (_) => const Scaffold()));
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Clue review expired.'), findsOneWidget);
    expect(find.text('Access or permissions · 2 lines'), findsNothing);
    nav.pop();
    await tester.pumpAndSettle();
    await _tapVisible(tester, 'Review clue lines');
    await _tapVisible(tester, 'Storage space · 1 line');
    final task = controller.tasks.removeLast();
    controller.notifyListeners();
    controller.tasks.add(task);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Clue review expired.'), findsOneWidget);
    expect(find.text('Reported line 3 · clue'), findsNothing);
    expect(controller.reads.length, 1);
  });

  testWidgets(
    'clue review rejects old callbacks after closing insights or reloading a denied page',
    (tester) async {
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_cluePage());
      await tester.pumpAndSettle();
      await _tapVisible(tester, 'Task insights');
      final button = find.byKey(const Key('task-clue-review-open'));
      final open = tester.widget<TextButton>(button).onPressed!;
      await _tapVisible(tester, 'Task insights');
      open();
      await tester.pumpAndSettle();
      expect(find.text('Access or permissions · 2 lines'), findsNothing);
      await _tapVisible(tester, 'Task insights');
      open();
      await tester.pumpAndSettle();
      expect(find.text('Access or permissions · 2 lines'), findsNothing);
      final newOpen = tester.widget<TextButton>(button).onPressed!;
      await tester.tap(find.byKey(const Key('task-detail-refresh')));
      newOpen();
      controller.replies.last.complete(
        const TaskInspection(logError: 'denied'),
      );
      await tester.pumpAndSettle();
      await _tapVisible(tester, 'Task insights');
      expect(find.text('Review clue lines'), findsNothing);
      expect(controller.reads.length, 2);
    },
  );

  testWidgets(
    'clue review uses second-page reported numbers and hides them after lock',
    (tester) async {
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next 100'));
      await tester.pump();
      controller.replies.last.complete(
        const TaskInspection(
          status: ServerTaskStatus(
            status: 'stopped',
            exitStatus: 'stopped with fixture error',
          ),
          log: TaskLogResult(
            malformedRecords: 0,
            entries: [
              TaskLogEntry(number: 101, text: 'TASK ERROR: Connection refused'),
              TaskLogEntry(number: 102, text: 'second page only'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tapVisible(tester, 'Task insights');
      await _tapVisible(tester, 'Review clue lines');
      await _tapVisible(tester, 'Connection failure · 1 line');
      expect(find.text('Reported line 101 · clue'), findsOneWidget);
      expect(find.text('second page only'), findsOneWidget);
      controller.changeForeground(false);
      controller.changeForeground(true);
      await tester.pumpAndSettle();
      expect(find.text('Clue review expired.'), findsOneWidget);
      expect(find.text('second page only'), findsNothing);
      expect(controller.reads, [
        (upid: 'preview-1', start: 0),
        (upid: 'preview-1', start: 100),
      ]);
    },
  );

  testWidgets(
    'find in loaded log revokes a vanished exact owner even if restored in one frame',
    (tester) async {
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Find in loaded log'));
      await tester.pumpAndSettle();
      final input = find.byKey(const Key('task-log-find-input'));
      await tester.enterText(input, 'Log line');
      await tester.pumpAndSettle();
      final nav = Navigator.of(tester.element(input));
      final owner = controller.tasks.removeLast();
      controller.notifyListeners();
      controller.tasks.add(owner);
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Log search expired.'), findsOneWidget);
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Find in loaded log'), findsNothing);
      await tester.tap(find.byKey(const Key('task-detail-refresh')));
      controller.replies.last.complete(_page(0));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Find in loaded log'), findsOneWidget);
      expect(controller.reads.length, 2);
    },
  );

  testWidgets(
    'find in loaded log does not retain terms across explicit manual paging',
    (tester) async {
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      final findButton = find.byTooltip('Find in loaded log');
      final input = find.byKey(const Key('task-log-find-input'));
      await tester.tap(findButton);
      await tester.pumpAndSettle();
      await tester.enterText(input, 'Log line 99');
      await tester.pumpAndSettle();
      expect(find.text('Reported line 99 · match'), findsOneWidget);
      Navigator.of(tester.element(input)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next 100'));
      await tester.pump();
      controller.replies.last.complete(_page(100));
      await tester.pumpAndSettle();
      await tester.tap(findButton);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      await tester.enterText(input, 'Log line 99');
      await tester.pumpAndSettle();
      expect(find.text('No match on this loaded page.'), findsOneWidget);
      expect(find.text('Reported line 99 · match'), findsNothing);
      await tester.enterText(input, 'Log line 101');
      await tester.pumpAndSettle();
      expect(find.text('Reported line 101 · match'), findsOneWidget);
      expect(controller.reads, [
        (upid: 'preview-1', start: 0),
        (upid: 'preview-1', start: 100),
      ]);
    },
  );

  testWidgets(
    'find in loaded log is literal, local, navigable and scoped at 320dp/200%',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1', scale: 2));
      controller.replies.single.complete(
        const TaskInspection(
          log: TaskLogResult(
            malformedRecords: 1,
            entries: [
              TaskLogEntry(number: 2, text: '.*雪🦊 .*雪🦊'),
              TaskLogEntry(number: 4, text: 'context nearby'),
              TaskLogEntry(number: 5, text: 'second .*雪🦊'),
              TaskLogEntry(number: 8, text: 'OTHER'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Find in loaded log'));
      await tester.pumpAndSettle();
      final input = find.byKey(const Key('task-log-find-input'));
      await tester.enterText(input, '.*雪🦊');
      await tester.pumpAndSettle();
      expect(find.text('Matching line 1 of 2'), findsOneWidget);
      expect(find.text('Reported line 2 · match'), findsOneWidget);
      expect(find.text('context nearby'), findsOneWidget);
      final next = find.byTooltip('Next matching line');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('Matching line 2 of 2'), findsOneWidget);
      expect(find.text('Reported line 5 · match'), findsOneWidget);
      final prev = find.byTooltip('Previous matching line');
      await tester.ensureVisible(prev);
      await tester.tap(prev);
      await tester.pumpAndSettle();
      expect(find.text('Matching line 1 of 2'), findsOneWidget);
      await tester.ensureVisible(input);
      await tester.enterText(input, 'other');
      await tester.pumpAndSettle();
      expect(
        find.text('No match in the searchable text on this partial page.'),
        findsOneWidget,
      );
      expect(controller.reads, [(upid: 'preview-1', start: 0)]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'find in loaded log retires on same-frame route cover and foreground loss',
    (tester) async {
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Find in loaded log'));
      await tester.pumpAndSettle();
      final input = find.byKey(const Key('task-log-find-input'));
      await tester.enterText(input, 'Log line 8');
      await tester.pumpAndSettle();
      final navigator = Navigator.of(tester.element(input));
      navigator.push<void>(MaterialPageRoute(builder: (_) => const Scaffold()));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Log search expired.'), findsOneWidget);
      expect(input, findsNothing);
      navigator.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Find in loaded log'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller?.text ?? '', isEmpty);
      await tester.enterText(input, 'Log line 4');
      controller.changeForeground(false);
      controller.changeForeground(true);
      await tester.pumpAndSettle();
      expect(find.text('Log search expired.'), findsOneWidget);
      expect(input, findsNothing);
      expect(controller.reads.length, 1);
    },
  );

  testWidgets(
    'find in loaded log cannot search an old page, denied log or stale callback',
    (tester) async {
      final controller = await _knownTaskController();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      final open = find.byTooltip('Find in loaded log');
      final oldCallback = tester
          .widget<IconButton>(find.byKey(const Key("task-log-find-open")))
          .onPressed!;
      await tester.tap(find.text('Next 100'));
      await tester.pump();
      oldCallback();
      await tester.pump();
      expect(find.byKey(const Key('task-log-find-input')), findsNothing);
      expect(open, findsNothing);
      controller.replies.last.complete(
        const TaskInspection(logError: 'Denied'),
      );
      await tester.pumpAndSettle();
      expect(open, findsNothing);
      expect(controller.reads, [
        (upid: 'preview-1', start: 0),
        (upid: 'preview-1', start: 100),
      ]);
    },
  );

  testWidgets(
    'portrait task review keeps first log line visible with history and paging',
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      const upid = 'UPID:pve-lab:A:B:C:vzdump:101:fixture@pve:';
      controller.serverTasks = const [
        RecentServerTask(
          upid: upid,
          node: 'pve-lab',
          operation: 'vzdump',
          status: 'stopped',
          exitStatus: 'backup failed',
        ),
      ];
      await tester.pumpWidget(_workspace(controller, upid));
      controller.replies.single.complete(
        TaskInspection(
          status: const ServerTaskStatus(
            status: 'stopped',
            exitStatus: 'backup failed',
          ),
          log: _page(0).log,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Failed').hitTestable(), findsOneWidget);
      expect(find.text('Task evidence').hitTestable(), findsOneWidget);
      expect(find.text('Log line 1').hitTestable(), findsOneWidget);
      expect(find.text('Next 100').hitTestable(), findsOneWidget);
      expect(controller.reads, [(upid: upid, start: 0)]);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Watch Brief separates worker result, evidence and log in ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 680);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = await _controller();
        const upid = 'UPID:pve-lab:A:B:C:vzdump:101:fixture@pve:';
        await tester.pumpWidget(
          _workspace(controller, upid, scale: 2, brightness: brightness),
        );
        final parentCanvas = Theme.of(
          tester.element(find.byType(TaskDetailsPage)),
        ).scaffoldBackgroundColor;
        Color canvas() => Theme.of(
          tester.element(find.byType(Scaffold)),
        ).scaffoldBackgroundColor;
        final reviewCanvas = canvas();
        expect(reviewCanvas, parentCanvas);
        expect(
          reviewCanvas,
          brightness == Brightness.dark
              ? const Color(0xff151619)
              : const Color(0xfffbf9f6),
        );
        controller.replies.single.complete(
          const TaskInspection(
            status: ServerTaskStatus(
              status: 'stopped',
              exitStatus: 'backup failed',
            ),
            log: TaskLogResult(
              malformedRecords: 0,
              entries: [
                TaskLogEntry(number: 31, text: 'Synthetic task evidence'),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(canvas(), reviewCanvas);
        expect(find.text('Worker status'), findsOneWidget);
        expect(find.text('Backup task'), findsOneWidget);
        expect(find.text('Failed'), findsOneWidget);
        expect(find.text('Exit: backup failed'), findsOneWidget);
        expect(find.byType(SelectableText), findsNothing);
        final scroll = _taskContentScroll();
        await tester.scrollUntilVisible(
          find.text('Synthetic task evidence').hitTestable(),
          160,
          scrollable: scroll,
        );
        expect(find.text('31').hitTestable(), findsOneWidget);
        expect(controller.reads, [(upid: upid, start: 0)]);
        controller.changeForeground(false);
        await tester.pumpAndSettle();
        expect(canvas(), reviewCanvas);
        expect(find.text('Task details expired.'), findsOneWidget);
        expect(find.text('Synthetic task evidence'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Task handoff previews and copies only classifier labels at 320dp and 200% text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final copies = _observeClipboard();
      final controller = await _controller();
      const upid = 'UPID:pve-lab:A:B:C:vzdump:101:private-user@pve:';
      await tester.pumpWidget(_workspace(controller, upid, scale: 2));
      controller.replies.single.complete(
        const TaskInspection(
          status: ServerTaskStatus(
            status: 'stopped',
            exitStatus: 'private-exit-text',
          ),
          log: TaskLogResult(
            malformedRecords: 0,
            entries: [
              TaskLogEntry(
                number: 1,
                text:
                    'TASK ERROR: https://private-address.invalid/token-secret: No space left on device',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(_handoffTile), findsNothing);
      expect(find.byKey(_handoffText), findsNothing);
      expect(copies, isEmpty);
      await _showTaskHandoff(tester);
      expect(copies, isEmpty);
      final preview = tester.widget<Text>(find.byKey(_handoffText)).data!;
      expect(
        preview,
        'VirtHelm task handoff (v1)\n'
        'Task status: Worker stopped with a non-OK result.\n'
        'Log evidence: Current page only.\n'
        'Log clue: Storage space\n'
        'Suggested next check: Review available space and storage health for this operation.\n'
        'A log clue does not establish the cause. Resource state was not independently verified.',
      );
      for (final secret in [
        upid,
        'Backup task',
        'pve-lab',
        'Preview lab',
        'private-user',
        'private-exit-text',
        'private-address.invalid',
        'token-secret',
      ]) {
        expect(preview, isNot(contains(secret)));
      }
      final copy = find.byKey(_handoffCopy);
      await tester.scrollUntilVisible(
        copy.hitTestable(),
        130,
        scrollable: find.descendant(
          of: find.byKey(const Key('task-detail-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(copy.hitTestable(), findsOneWidget);
      await tester.tap(copy);
      await tester.pumpAndSettle();

      expect(copies, [preview]);
      expect(find.text('Copied to clipboard.'), findsOneWidget);
      expect(controller.reads, [(upid: upid, start: 0)]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stale Task handoff callbacks cannot copy after refresh, paging, rebind, coverage, or scope expiry',
    (tester) async {
      final copies = _observeClipboard();
      final controller = await _controller();
      const upid = 'UPID:pve-lab:A:B:C:hamigrate:101:fixture@pve:';
      await tester.pumpWidget(_workspace(controller, upid));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();

      Future<VoidCallback> preview() async {
        await _showTaskHandoff(tester);
        expect(
          tester.widget<Text>(find.byKey(_handoffText)).data,
          contains('HA request accepted; placement is not confirmed.'),
        );
        return tester.widget<FilledButton>(find.byKey(_handoffCopy)).onPressed!;
      }

      final oldCopy = await preview();
      await tester.tap(find.byKey(const Key('task-detail-refresh')));
      oldCopy(); // Previous frame's callback before the loading frame.
      await tester.pump();
      expect(find.byKey(_handoffText), findsNothing);
      expect(copies, isEmpty);
      controller.replies.last.complete(_page(0));
      await tester.pumpAndSettle();
      expect(find.byKey(_handoffText), findsNothing);
      final pagedCopy = await preview();
      await tester.tap(find.text('Next 100'));
      pagedCopy();
      await tester.pump();
      controller.replies.last.complete(_page(100));
      await tester.pumpAndSettle();
      final coveredCopy = await preview();
      final context = tester.element(find.byType(TaskDetailsPage));
      final navigator = Navigator.of(context);
      unawaited(
        navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Another route')),
          ),
        ),
      );
      coveredCopy(); // Current route is no longer on top.
      await tester.pumpAndSettle();
      expect(copies, isEmpty);
      navigator.pop();
      await tester.pumpAndSettle();

      final rebindCopy = tester
          .widget<FilledButton>(find.byKey(_handoffCopy))
          .onPressed!;
      await tester.pumpWidget(_workspace(controller, '${upid}replacement'));
      rebindCopy();
      controller.replies.last.complete(_page(0));
      await tester.pumpAndSettle();
      await _showTaskHandoff(tester);
      final expiredCopy = tester
          .widget<FilledButton>(find.byKey(_handoffCopy))
          .onPressed!;
      controller.inspectionEpoch++;
      controller.notifyListeners();
      expiredCopy();
      await tester.pumpAndSettle();

      expect(copies, isEmpty);
      expect(find.byKey(_handoffText), findsNothing);
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(controller.reads.map((r) => r.start), [0, 0, 100, 0]);
    },
  );

  testWidgets(
    'the app-lock foreground gate never replays an in-flight handoff or accepts a stale clipboard action',
    (tester) async {
      final acknowledgement = Completer<void>();
      final copies = _observeClipboard(acknowledgement: acknowledgement.future);
      final controller = await _controller();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      await _showTaskHandoff(tester);
      final copy = find.byKey(_handoffCopy);
      final callback = tester.widget<FilledButton>(copy).onPressed!;
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      callback(); // Duplicate activation before the next frame.
      await tester.pumpAndSettle();
      expect(copies, hasLength(1));
      expect(tester.widget<FilledButton>(copy).onPressed, isNull);
      expect(find.text('Copied to clipboard.'), findsNothing);

      controller.changeForeground(false);
      acknowledgement.complete();
      await tester.pumpAndSettle();
      controller.changeForeground(true);
      await tester.pumpAndSettle();
      callback(); // An older action cannot be reused after unlock.
      await tester.pumpAndSettle();

      expect(copies, hasLength(1));
      expect(find.byKey(_handoffText), findsNothing);
      expect(find.text('Copied to clipboard.'), findsNothing);
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(controller.reads, [(upid: 'preview-1', start: 0)]);
    },
  );

  testWidgets(
    'closing Task insights blocks hidden copy actions and drops delayed feedback',
    (tester) async {
      final acknowledgement = Completer<void>();
      final copies = _observeClipboard(acknowledgement: acknowledgement.future);
      final controller = await _controller();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(_page(0));
      await tester.pumpAndSettle();
      await _showTaskHandoff(tester);
      final copy = find.byKey(_handoffCopy);
      final oldCopy = tester.widget<FilledButton>(copy).onPressed!;
      final insights = find.text('Task insights');
      Future<void> closeInsights() async {
        await tester.scrollUntilVisible(
          insights.hitTestable(),
          -140,
          scrollable: _taskContentScroll(),
        );
        await tester.tap(insights);
      }

      await closeInsights();
      oldCopy(); // Clipboard must be blocked before the collapse animates.
      await tester.pumpAndSettle();
      expect(copies, isEmpty);
      expect(find.byKey(_handoffText), findsNothing);

      await _showTaskHandoff(tester);
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(copies, hasLength(1));
      await closeInsights();
      await tester.pumpAndSettle();
      expect(find.byKey(_handoffText), findsNothing);

      await _showTaskHandoff(tester);
      acknowledgement.complete();
      await tester.pumpAndSettle();
      expect(find.text('Copied to clipboard.'), findsNothing);

      oldCopy();
      await tester.pumpAndSettle();
      expect(copies, hasLength(1));
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      expect(copy.hitTestable(), findsOneWidget);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(copies, hasLength(2));
      expect(find.text('Copied to clipboard.'), findsOneWidget);
      expect(controller.reads.length, 1);
    },
  );

  testWidgets(
    'clipboard failure is honest and partial task data is not promoted to evidence',
    (tester) async {
      final copies = _observeClipboard(
        error: PlatformException(code: 'denied', message: 'clipboard-secret'),
      );
      final controller = await _controller();
      await tester.pumpWidget(_workspace(controller, 'preview-1'));
      controller.replies.single.complete(
        const TaskInspection(
          status: ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
          statusError: 'status-price-private',
          log: TaskLogResult(
            malformedRecords: 1,
            entries: [
              TaskLogEntry(number: 1, text: 'ERROR: Permission denied'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _showTaskHandoff(tester);
      final preview = tester.widget<Text>(find.byKey(_handoffText)).data!;
      expect(preview, contains('Task status: Unavailable.'));
      expect(preview, contains('Log evidence: This page is incomplete.'));
      expect(preview, isNot(contains('Log clue:')));
      expect(preview, isNot(contains('status-price-private')));
      final copy = find.byKey(_handoffCopy);
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(copies, [preview]);
      expect(find.text('Clipboard copy failed.'), findsOneWidget);
      expect(find.text('Copied to clipboard.'), findsNothing);
      expect(find.textContaining('clipboard-secret'), findsNothing);
      expect(controller.reads.length, 1);
    },
  );

  testWidgets(
    'Task Insights reflects only the current evidence, without extra reads, at 320dp and 200 percent',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final controller = await _controller();
      const upid = 'UPID:pve-lab:A:B:C:vzdump:101:fixture@pve:';
      const newUpid = 'UPID:pve-lab:A:B:D:vzdump:102:fixture@pve:';
      final old = TaskInspection(
        status: const ServerTaskStatus(
          status: 'stopped',
          exitStatus: 'fixture error',
        ),
        log: TaskLogResult(
          malformedRecords: 0,
          entries: [
            const TaskLogEntry(
              number: 1,
              text: 'TASK ERROR: private-fixture-data: No space left on device',
            ),
            for (var i = 2; i <= 100; i++)
              TaskLogEntry(number: i, text: 'Line $i'),
          ],
        ),
      );

      await tester.pumpWidget(_workspace(controller, upid, scale: 2));
      controller.replies.single.complete(old);
      await tester.pumpAndSettle();
      final scroll = find.descendant(
        of: find.byKey(const Key('task-detail-scroll')),
        matching: find.byType(Scrollable),
      );
      final tile = find.byKey(const Key('task-insights'));
      Future<void> show(Finder target, double delta) async {
        await tester.scrollUntilVisible(
          target.hitTestable(),
          delta,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
      }

      Future<void> open() async {
        await show(tile, 140);
        await tester.tap(tile);
        await tester.pumpAndSettle();
      }

      final capacity = find.text('Log clue: Storage space');
      await open();
      await show(capacity, 130);
      expect(capacity.hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: tile,
          matching: find.textContaining('private-fixture-data'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: tile,
          matching: find.textContaining('fixture error'),
        ),
        findsNothing,
      );
      expect(controller.reads, [(upid: upid, start: 0)]);

      await tester.tap(find.text('Next 100'));
      await tester.pump();
      expect(capacity, findsNothing);
      controller.replies.last.complete(
        const TaskInspection(
          status: ServerTaskStatus(
            status: 'stopped',
            exitStatus: 'fixture error',
          ),
          log: TaskLogResult(
            malformedRecords: 1,
            entries: [
              TaskLogEntry(number: 101, text: 'TASK ERROR: Permission denied'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await open();
      await show(find.text('Log evidence: This page is incomplete.'), 140);
      expect(capacity, findsNothing);
      expect(find.text('Log clue: Access or permissions'), findsNothing);
      expect(controller.reads, [
        (upid: upid, start: 0),
        (upid: upid, start: 100),
      ]);

      await tester.pumpWidget(_workspace(controller, newUpid, scale: 2));
      await tester.pump();
      expect(capacity, findsNothing);
      controller.changeForeground(false);
      controller.replies.last.complete(
        old,
      ); // An obsolete response after backgrounding.
      await tester.pumpAndSettle();
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(tile, findsNothing);
      expect(controller.reads, [
        (upid: upid, start: 0),
        (upid: upid, start: 100),
        (upid: newUpid, start: 0),
      ]);
      controller.changeForeground(true);
      await tester.pumpWidget(_workspace(controller, upid, scale: 2));
      controller.replies.last.complete(old);
      await tester.pumpAndSettle();
      await open();
      await show(capacity, 130);
      final readsBeforeSwitch = controller.reads.toList();
      controller.active = const ConnectionProfile(
        id: 'another-profile',
        name: 'Other fixture',
        endpoint: 'https://other.invalid',
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(tile, findsNothing);
      expect(capacity, findsNothing);
      expect(controller.reads, readsBeforeSwitch);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ambiguous exits never produce a failed header, raw exit or log clue',
    (tester) async {
      final controller = await _controller();
      const upid = 'UPID:pve-lab:A:B:C:vzdump:101:fixture@pve:';
      await tester.pumpWidget(_workspace(controller, upid));
      final refresh = find.byKey(const Key('task-detail-refresh'));
      Future<void> respond(String exit, {bool reload = true}) async {
        if (reload) {
          await tester.tap(refresh);
          await tester.pump();
        }
        controller.replies.last.complete(
          TaskInspection(
            status: ServerTaskStatus(status: 'stopped', exitStatus: exit),
            log: const TaskLogResult(
              malformedRecords: 0,
              entries: [
                TaskLogEntry(
                  number: 1,
                  text: 'TASK ERROR: No space left on device',
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final tile = find.byKey(const Key('task-insights'));
      await respond('unknown', reload: false);
      for (final exit in [
        'unknown',
        'ok',
        '',
        'ambiguous\u0000exit',
        'x' * 501,
      ]) {
        if (exit != 'unknown') await respond(exit);
        expect(find.text('Unknown'), findsOneWidget);
        expect(find.text('Failed'), findsNothing);
        expect(find.textContaining('Exit:'), findsNothing);
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(
          find.text('Task status: Worker stopped; the result is unknown.'),
          findsOneWidget,
        );
        expect(find.text('Log clue: Storage space'), findsNothing);
      }
      await respond('fixture failure');
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('Exit: fixture failure'), findsOneWidget);
      await respond('OK');
      expect(find.text('Succeeded'), findsOneWidget);
      expect(find.text('Exit: OK'), findsOneWidget);
      expect(controller.reads.length, 7);
    },
  );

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
