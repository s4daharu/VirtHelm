import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';
import 'package:virthelm/ui/watch_brief_theme.dart';

final class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials value) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

final class _TasksController extends AppController {
  _TasksController(ProfileRepository repo) : super(repository: repo);

  int refreshPresses = 0;

  @override
  bool get canRefreshManually => !refreshing;

  @override
  Future<void> refreshManually() async {
    refreshPresses++;
    refreshing = true;
    notifyListeners();
  }

  void setHistory(List<RecentServerTask> rows, {String? warning}) {
    serverTasks = rows;
    serverTaskMessage = warning;
    refreshing = false;
    notifyListeners();
  }
}

const _ha = RecentServerTask(
  node: 'pve-east',
  upid: 'UPID:pve-east:00000001:00000001:00000001:hamigrate:101:fixture@pve:',
  operation: 'hamigrate',
  status: 'stopped',
  exitStatus: 'not accepted',
  resourceId: '101',
);
const _ok = RecentServerTask(
  node: 'pve-west',
  upid: 'UPID:pve-west:00000002:00000002:00000002:qmstart:202:fixture@pve:',
  operation: 'qmstart',
  status: 'stopped',
  exitStatus: 'OK',
  resourceId: '202',
);

Future<_TasksController> _open(
  WidgetTester tester,
  Brightness brightness, {
  List<RecentServerTask> rows = const [],
  List<TrackedTask> tracked = const [],
  String? warning,
}) async {
  tester.view.physicalSize = const Size(320, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final controller = _TasksController(
    ProfileRepository(await SharedPreferences.getInstance(), _Vault()),
  );
  addTearDown(controller.dispose);
  controller.active = const ConnectionProfile(
    id: 'fixture',
    name: 'Studio rack',
    endpoint: 'https://fixture.invalid',
  );
  controller.tasks.addAll(tracked);
  controller.setHistory(rows, warning: warning);
  await tester.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)),
        child: child!,
      ),
      home: AnimatedBuilder(
        animation: controller,
        builder: (_, _) => ShellPage(controller: controller),
      ),
    ),
  );
  await _tab(tester, 2);
  expect(
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
    2,
  );
  expect(find.byKey(const Key('task-history-scroll')), findsOneWidget);
  return controller;
}

Future<void> _tab(WidgetTester tester, int index) async {
  await tester.tap(find.byType(NavigationDestination).at(index));
  await tester.pumpAndSettle();
}

Finder get _taskScroll => find
    .descendant(
      of: find.byKey(const Key('task-history-scroll')),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _show(WidgetTester tester, Finder target) async {
  if (target.evaluate().isNotEmpty) {
    await tester.ensureVisible(target);
  } else {
    await tester.scrollUntilVisible(target, 150, scrollable: _taskScroll);
  }
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
}

void main() {
  for (final (brightness, baseColor) in [
    (Brightness.light, const Color(0xfffbf9f6)),
    (Brightness.dark, const Color(0xff151619)),
  ]) {
    testWidgets(
      'Tasks uses readable Watch Brief rows at 200% in ${brightness.name}',
      (tester) async {
        final controller = await _open(
          tester,
          brightness,
          rows: [_ha, _ok],
          tracked: [
            TrackedTask(
              upid:
                  'UPID:pve-east:00000003:00000003:00000003:qmstop:303:fixture@pve:',
              node: 'pve-east',
              title: 'Locally tracked stop',
              startedAt: DateTime.utc(2026, 12, 5),
              outcome: OperationOutcome.failed,
            ),
          ],
        );
        final title = find.byKey(const Key('shell-workspace-title'));
        expect(
          Theme.of(tester.element(title)).scaffoldBackgroundColor,
          baseColor,
        );
        expect(find.text('Worker activity'), findsOneWidget);

        final failure = find.byKey(const ValueKey('task-summary-failed'));
        await _show(tester, failure);
        await tester.tap(failure);
        await tester.pumpAndSettle();
        final localFailure = find.text('failed');
        await _show(tester, localFailure);
        expect(
          tester.widget<Text>(localFailure).style?.color,
          Theme.of(tester.element(localFailure)).colorScheme.error,
        );
        expect(
          find.byIcon(Icons.error_outline_rounded).hitTestable(),
          findsOneWidget,
        );
        final visible = find.text('1 OF 2 VISIBLE');
        await _show(tester, visible);
        final rowTitle = find.text('HA migration request • 101');
        await _show(tester, rowTitle);
        expect(tester.widget<Text>(rowTitle).maxLines, isNull);
        expect(
          find.ancestor(of: rowTitle, matching: find.byType(Card)),
          findsNothing,
        );
        final result = find.text('Request unconfirmed');
        expect(tester.widget<Text>(result).maxLines, isNull);
        expect(
          tester.widget<Text>(result).style?.color,
          WatchBriefPalette.of(tester.element(result)).attention,
        );
        expect(
          find.byIcon(Icons.help_outline_rounded).hitTestable(),
          findsOneWidget,
        );
        expect(find.text('Start VM • 202'), findsNothing);

        await _tab(tester, 0);
        await _tab(tester, 2);
        expect(
          find.byKey(const Key('shell-selected-destination')).hitTestable(),
          findsOneWidget,
        );
        expect(find.text('Start VM • 202'), findsNothing);
        expect(controller.refreshPresses, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'loading and partial history never look like a confirmed empty result',
    (tester) async {
      final controller = await _open(tester, Brightness.light);
      await _show(tester, find.text('No recent tasks visible'));
      await tester.tap(find.byTooltip('Refresh inventory'));
      await tester.pump();
      expect(controller.refreshPresses, 1);
      expect(find.text('Task history is loading'), findsOneWidget);
      expect(find.text('No recent tasks visible'), findsNothing);
      expect(tester.takeException(), isNull);

      controller.setHistory(
        [],
        warning: 'Some node task history is unavailable.',
      );
      await tester.pumpAndSettle();
      expect(find.text('Task history has gaps'), findsOneWidget);
      expect(
        find.text('Some node task history is unavailable.'),
        findsOneWidget,
      );
      expect(find.text('No recent tasks visible'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
