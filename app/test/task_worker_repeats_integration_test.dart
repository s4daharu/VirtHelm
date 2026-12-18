import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/shell.dart';

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!audit',
  secret: 'synthetic',
);
final _now = DateTime.utc(2026, 12, 18, 10);
final _entry = find.byKey(const Key('open-task-worker-repeats'));
const _title = 'Repeated worker results';
const _expired = 'Worker review expired';

RecentServerTask _worker(int pid, int minute) {
  final start = _now.subtract(Duration(minutes: minute + 1));
  final epoch = start.millisecondsSinceEpoch ~/ 1000;
  return RecentServerTask(
    upid:
        'UPID:pve-a:${pid.toRadixString(16).padLeft(8, '0')}:00000033:'
        '${epoch.toRadixString(16)}:qmstart:123:private@pve!credential:',
    node: 'pve-a',
    operation: 'qmstart',
    actor: 'private@pve!credential',
    status: 'stopped',
    resourceId: '123',
    exitStatus: 'private failure text',
    startedAt: start,
    endedAt: _now.subtract(Duration(minutes: minute)),
  );
}

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

// The accepted recent-task window belongs to an inventory observation; the
// production gateway advertises the existing schedule capability as well.
final class _Gateway implements PveGateway, BackupScheduleGateway {
  final calls = <String>[];
  bool authRejected = false;
  bool failTaskRead = false;
  ReadCollection<RecentServerTask> history = ReadCollection(
    values: [_worker(1, 5), _worker(2, 2)],
    permissionDeniedNodes: 1,
  );
  @override
  Future<String> version() async {
    calls.add('version');
    return '9.2.0';
  }

  @override
  Future<Inventory> inventory() async {
    calls.add('inventory');
    return Inventory.fromResources([
      {'type': 'node', 'node': 'pve-a', 'status': 'online'},
      {'type': 'node', 'node': 'pve-b', 'status': 'online'},
    ], fetchedAt: _now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls.add('storage');
    return ReadCollection(values: const []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls.add('tasks');
    if (authRejected) {
      throw const PveFailure('Fixture auth failure', status: 401);
    }
    if (failTaskRead) throw const PveFailure('Fixture task read failed');
    return history;
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected action ${invocation.memberName}');
}

typedef _Fixture = ({
  AppController controller,
  GlobalKey<NavigatorState> navigator,
  _Gateway gateway,
});

void _testTasks(
  String description,
  Future<void> Function(WidgetTester, _Fixture) exercise, {
  Size size = const Size(420, 830),
  double scale = 1,
}) {
  testWidgets(description, (tester) async {
    await tester.binding.setSurfaceSize(size);
    SharedPreferences.setMockInitialValues({});
    final repository = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    await repository.save(_profile, _credentials);
    await repository.setActive(_profile.id);
    final gateway = _Gateway();
    final controller = AppController(
      repository: repository,
      gatewayFactory: (_, _) => gateway,
      inventoryClock: () => _now,
    );
    try {
      await controller.initialize();
      expect(controller.taskWorkerRepeatScope, isNotNull);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => ShellPage(controller: controller),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.timeline_outlined));
      await tester.pumpAndSettle();
      await exercise(tester, (
        controller: controller,
        navigator: navigator,
        gateway: gateway,
      ));
    } finally {
      // Close observation timers before testWidgets checks for pending timers.
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.binding.setSurfaceSize(null);
    }
  });
}

Future<void> _tapReview(WidgetTester tester) async {
  expect(_entry, findsOneWidget);
  await tester.ensureVisible(_entry);
  await tester.pumpAndSettle();
  await tester.tap(_entry);
  await tester.pumpAndSettle();
  expect(find.text(_title), findsOneWidget);
}

void main() {
  _testTasks(
    'Tasks opens an unfiltered, redacted review without I/O at 200%',
    (tester, app) async {
      final search = find.byKey(const Key('task-history-search'));
      await tester.scrollUntilVisible(
        search,
        100,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('task-history-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.enterText(search, 'no-matching-worker');
      await tester.pumpAndSettle();
      final calls = List.of(app.gateway.calls);
      await _tapReview(tester);
      final report = find.byKey(const Key('worker-repeat-scroll'));
      expect(find.textContaining('permission'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('2026-12-18 09:58:00 UTC'),
        130,
        scrollable: find.descendant(
          of: report,
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Start VM'), findsOneWidget);
      expect(find.text('pve-a'), findsOneWidget);
      expect(find.text('2026-12-18 09:55:00 UTC'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(find.textContaining('UPID:'), findsNothing);
      expect(app.gateway.calls, calls);
      expect(tester.takeException(), isNull);
      app.navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('no-matching-worker'), findsOneWidget);
    },
    size: const Size(320, 700),
    scale: 2,
  );

  _testTasks(
    'replaced evidence rejects stale press and expires the open report',
    (tester, app) async {
      final stalePress = tester.widget<OutlinedButton>(_entry).onPressed!;
      await app.controller.refresh();
      // Do not pump: this is the callback from the old rendered observation.
      stalePress();
      await tester.pumpAndSettle();
      expect(find.text(_title), findsNothing);
      await _tapReview(tester);
      await app.controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text(_expired), findsOneWidget);
      expect(find.text('2026-12-18 09:58:00 UTC'), findsNothing);
    },
  );

  _testTasks('reactivating the same profile retires its open report', (
    tester,
    app,
  ) async {
    final initialGeneration = app.controller.connectionGeneration;
    await _tapReview(tester);
    await app.controller.activate(_profile);
    await tester.pumpAndSettle();
    expect(app.controller.connectionGeneration, isNot(initialGeneration));
    expect(find.text(_expired), findsOneWidget);
  });

  _testTasks('a same-frame push and pop expires the report', (
    tester,
    app,
  ) async {
    await _tapReview(tester);
    final nav = app.navigator.currentState!;
    nav.push<void>(
      MaterialPageRoute<void>(builder: (_) => const Text('Overlay')),
    );
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text(_expired), findsOneWidget);
  });

  _testTasks('foreground and network loss cannot preserve the report', (
    tester,
    app,
  ) async {
    await _tapReview(tester);
    app.controller.setForeground(false);
    app.controller.setForeground(true);
    await tester.pumpAndSettle();
    expect(find.text(_expired), findsOneWidget);
    app.navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await app.controller.refresh();
    await tester.pumpAndSettle();
    await _tapReview(tester);
    app.controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    await tester.pumpAndSettle();
    expect(find.text(_expired), findsOneWidget);
  });

  for (final auth in [false, true]) {
    _testTasks(
      '${auth ? 'auth rejection' : 'failed read'} invalidates accepted history',
      (tester, app) async {
        await _tapReview(tester);
        app.gateway.authRejected = auth;
        app.gateway.failTaskRead = !auth;
        await app.controller.refresh();
        await tester.pumpAndSettle();
        expect(find.text(_expired), findsOneWidget);
        app.navigator.currentState!.pop();
        await tester.pumpAndSettle();
        expect(_entry, findsNothing);
      },
    );
  }
}
