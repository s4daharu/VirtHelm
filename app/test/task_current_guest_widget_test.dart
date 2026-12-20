import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/task_details_page.dart';

const _profile = ConnectionProfile(
  id: 'lab',
  name: 'Fixture lab',
  endpoint: 'https://example.invalid',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!preview',
  secret: 'synthetic',
);
final _now = DateTime.utc(2026, 12, 20, 12);
final _start = _now.subtract(const Duration(minutes: 15));
final _row = RecentServerTask(
  upid:
      'UPID:alpha:00000001:00000002:${(_start.millisecondsSinceEpoch ~/ 1000).toRadixString(16)}:qmstop:101:private@pve!fixture:',
  node: 'alpha',
  operation: 'qmstop',
  status: 'stopped',
  resourceId: '101',
  actor: 'private@pve!fixture',
  startedAt: _start,
  endedAt: _start.add(const Duration(seconds: 5)),
  exitStatus: 'fixture non-OK',
);

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

class _Gateway implements PveGateway, BackupScheduleGateway {
  final calls = <String>[];
  bool conflictingTarget = false;
  String candidateStatus = 'running';
  ReadCollection<RecentServerTask> tasks = ReadCollection(values: [_row]);
  @override
  Future<String> version() async {
    calls.add('version');
    return '9.2.0';
  }

  @override
  Future<Inventory> inventory() async {
    calls.add('inventory');
    return Inventory.fromResources([
      {'type': 'node', 'node': 'alpha', 'status': 'online'},
      {
        'type': 'qemu',
        'node': 'alpha',
        'vmid': 101,
        'name': 'Candidate guest',
        'status': candidateStatus,
      },
      if (conflictingTarget)
        {
          'type': 'lxc',
          'node': 'alpha',
          'vmid': 101,
          'name': 'Conflicting guest',
          'status': 'stopped',
        },
    ], fetchedAt: _now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls.add('storage');
    return ReadCollection(values: []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls.add('tasks');
    return tasks;
  }

  @override
  Future<ServerTaskStatus> taskStatus(TrackedTask task) async {
    expect((task.node, task.upid), ('alpha', _row.upid));
    calls.add('task status');
    return const ServerTaskStatus(
      status: 'stopped',
      exitStatus: 'fixture non-OK',
    );
  }

  @override
  Future<TaskLogResult> taskLog(
    String node,
    String upid, {
    int start = 0,
    bool retryRead = true,
    int limit = 100,
  }) async {
    expect((node, upid), ('alpha', _row.upid));
    calls.add('task logs');
    return const TaskLogResult(entries: [], malformedRecords: 0);
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected gateway call ${invocation.memberName}');
}

Future<void> _open(
  WidgetTester tester,
  _Gateway gateway,
  Future<void> Function(AppController, GlobalKey<NavigatorState>) exercise, {
  double scale = 1,
}) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(_profile, _credentials);
  final controller = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    inventoryClock: () => _now,
  );
  final navigation = GlobalKey<NavigatorState>();
  try {
    await controller.initialize();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigation,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: TaskDetailsPage(
          controller: controller,
          entrySession: controller.taskInspectionSession!,
          node: 'alpha',
          upid: _row.upid,
          title: 'Force stop VM',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('task-audit-evidence')));
    await exercise(controller, navigation);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  final scrollable = find.byType(Scrollable).first;
  if (target.evaluate().isNotEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  if (target.hitTestable().evaluate().isEmpty) {
    final up = target.evaluate().isNotEmpty && tester.getCenter(target).dy < 0;
    await tester.scrollUntilVisible(
      target.hitTestable(),
      up ? -115 : 115,
      scrollable: scrollable,
    );
  }
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'preview a current guest candidate before opening an ordinary Overview, without additional requests',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _Gateway();
      await _open(tester, gateway, (controller, nav) async {
        gateway.calls.clear();
        await _tap(tester, find.text('Find current guest by reported ID'));
        expect(find.text('Current guest candidate'), findsOneWidget);
        expect(find.text('Candidate guest'), findsOneWidget);
        expect(find.textContaining('ID may have been reused'), findsOneWidget);
        expect(find.textContaining('private@pve'), findsNothing);
        expect(find.byType(GuestPage), findsNothing);
        expect(controller.recentResources, isEmpty);
        expect(gateway.calls, isEmpty);
        await _tap(tester, find.text('Open guest overview'));
        expect(find.byType(GuestPage), findsOneWidget);
        expect(
          tester.widget<GuestPage>(find.byType(GuestPage)).guest.name,
          'Candidate guest',
        );
        expect(gateway.calls, isEmpty);
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Guest candidate review expired.'), findsOneWidget);
        expect(find.text('Candidate guest'), findsNothing);
      }, scale: 2);
    },
  );
  testWidgets('cover permanently retires the candidate and its held callback', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _open(tester, gateway, (_, nav) async {
      gateway.calls.clear();
      await _tap(tester, find.text('Find current guest by reported ID'));
      final button = find.byKey(const Key('open-task-current-guest-overview'));
      final open = tester.widget<FilledButton>(button).onPressed!;
      nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const SizedBox()),
      );
      nav.currentState!.pop();
      open();
      await tester.pumpAndSettle();
      expect(find.text('Guest candidate review expired.'), findsOneWidget);
      expect(find.text('Candidate guest'), findsNothing);
      expect(find.byType(GuestPage), findsNothing);
      expect(gateway.calls, isEmpty);
    });
  });

  testWidgets(
    'foreground loss after choosing but before the Overview is built rejects adoption',
    (tester) async {
      final gateway = _Gateway();
      await _open(tester, gateway, (controller, _) async {
        gateway.calls.clear();
        await _tap(tester, find.text('Find current guest by reported ID'));
        final button = find.byKey(
          const Key('open-task-current-guest-overview'),
        );
        tester.widget<FilledButton>(button).onPressed!();
        controller.setForeground(false);
        await tester.pumpAndSettle();
        expect(find.text('Guest candidate review expired.'), findsOneWidget);
        expect(find.byType(GuestPage), findsNothing);
        expect(controller.recentResources, isEmpty);
        expect(gateway.calls, isEmpty);
      });
    },
  );

  testWidgets(
    'ambiguous inventory and omitted task rows do not offer this navigation',
    (tester) async {
      final gateway = _Gateway()..conflictingTarget = true;
      await _open(tester, gateway, (controller, _) async {
        expect(find.text('Find current guest by reported ID'), findsNothing);
        gateway.conflictingTarget = false;
        gateway.tasks = ReadCollection(values: [_row], omittedRecords: 1);
        await controller.refresh();
        await tester.pumpAndSettle();
        expect(find.text('Find current guest by reported ID'), findsNothing);
        expect(find.text('Task evidence'), findsOneWidget);
      });
    },
  );
  testWidgets(
    'an overlay pushed and popped before first Overview build blocks adoption',
    (tester) async {
      final gateway = _Gateway()..candidateStatus = 'paused';
      await _open(tester, gateway, (controller, nav) async {
        gateway.calls.clear();
        await _tap(tester, find.text('Find current guest by reported ID'));
        expect(
          find.text('Inventory status: Unknown or unrecognized'),
          findsOneWidget,
        );
        final button = find.byKey(
          const Key('open-task-current-guest-overview'),
        );
        final open = tester.widget<FilledButton>(button).onPressed!;
        open();
        nav.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => const SizedBox()),
        );
        nav.currentState!.pop();
        open();
        await tester.pumpAndSettle();
        expect(find.byType(GuestPage), findsNothing);
        expect(find.text('Guest candidate review expired.'), findsOneWidget);
        expect(controller.recentResources, isEmpty);
        expect(gateway.calls, isEmpty);
      });
    },
  );
}
