import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/guest_page.dart';

const profile = ConnectionProfile(
  id: 'lab',
  name: 'Example',
  endpoint: 'https://example.invalid',
);
const credential = ApiCredentials(
  tokenId: 'fixture@pve!test',
  secret: 'fixture',
);

class TestLock extends Fake implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction a) async =>
      AppLockProof.verified;
}

class Vault extends Fake implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => credential;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
}

class Gateway extends Fake implements PveGateway, BackupScheduleGateway {
  int calls = 0;
  DateTime now = DateTime.utc(2026, 12, 19, 12);
  bool denied = false;
  String node = 'alpha';
  @override
  Future<String> version() async {
    calls++;
    return '9.2';
  }

  @override
  Future<Inventory> inventory() async {
    calls++;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'alpha', 'status': 'online'},
      {'type': 'node', 'node': 'beta', 'status': 'online'},
      {
        'type': 'qemu',
        'node': node,
        'vmid': 101,
        'name': 'Web',
        'status': 'running',
      },
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls++;
    return ReadCollection(values: []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls++;
    if (denied) throw const PveFailure('fixture', status: 401);
    final start = now.subtract(const Duration(seconds: 30));
    return ReadCollection(
      values: [
        RecentServerTask.fromApi({
          'upid':
              'UPID:alpha:00000001:00000002:${(start.millisecondsSinceEpoch ~/ 1000).toRadixString(16)}:qmstart:101:private@pve:',
          'node': 'alpha',
          'type': 'qmstart',
          'user': 'private@pve',
          'id': '101',
          'status': 'OK',
          'starttime': start.millisecondsSinceEpoch ~/ 1000,
          'endtime': now.millisecondsSinceEpoch ~/ 1000,
        }, node: 'alpha'),
      ],
    );
  }

  @override
  void close() {}
}

void main() {
  late Gateway gateway;
  late AppController controller;
  final navigator = GlobalKey<NavigatorState>();
  final entry = find.byKey(const Key('guest-power-timeline-entry'));
  final expired = find.text('Timeline expired');
  Future<void> init(
    WidgetTester t, {
    bool narrow = false,
    ValueNotifier<bool>? visible,
    ValueNotifier<AppLockController>? locks,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      Vault(),
    );
    await repo.save(profile, credential);
    gateway = Gateway();
    controller = AppController(
      repository: repo,
      gatewayFactory: (_, _) => gateway,
      inventoryClock: () => gateway.now,
    );
    await controller.activate(profile);
    addTearDown(controller.dispose);
    if (narrow) {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 840);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
    }
    Widget origin() => GuestPage(
      controller: controller,
      guest: controller.inventory!.guests.single,
      profileId: profile.id,
      generation: controller.connectionGeneration,
    );
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
          child: locks == null
              ? child!
              : ValueListenableBuilder(
                  valueListenable: locks,
                  builder: (_, lock, _) =>
                      AppLockScope(lock: lock, child: child!),
                ),
        ),
        home: visible == null
            ? origin()
            : ValueListenableBuilder(
                valueListenable: visible,
                builder: (_, show, _) => show ? origin() : const SizedBox(),
              ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    final list = find.byKey(const Key('guest-overview-list'));
    await t.scrollUntilVisible(
      entry,
      120,
      scrollable: find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first,
    );
    await t.ensureVisible(entry);
    await t.tap(entry);
    await t.pumpAndSettle();
    expect(
      find.byKey(const Key('guest-power-timeline-report')),
      findsOneWidget,
    );
  }

  testWidgets(
    'Guest Overview at 320dp/200% shows exact completed worker with no additional requests or raw data',
    (t) async {
      await init(t, narrow: true);
      final before = gateway.calls;
      await open(t);
      final report = find.byKey(const Key('guest-power-timeline-report'));
      await t.scrollUntilVisible(
        find.text('Start VM'),
        120,
        scrollable: find
            .descendant(of: report, matching: find.byType(Scrollable))
            .first,
      );
      expect(find.text('Worker result: OK'), findsOneWidget);
      expect(find.textContaining('UPID:'), findsNothing);
      expect(find.textContaining('private@'), findsNothing);
      expect(gateway.calls, before);
      expect(t.takeException(), isNull);
      controller.setForeground(false);
    },
  );
  for (final replacement in [false, true]) {
    testWidgets(
      'open report expires across lock/reacquire or changed lock owner: $replacement',
      (t) async {
        final first = AppLockController(TestLock()),
            second = AppLockController(TestLock());
        for (final lock in [first, second]) {
          await lock.load();
          await lock.authenticate(AppLockAction.open);
        }
        final locks = ValueNotifier(first);
        await init(t, locks: locks);
        await open(t);
        if (replacement) {
          locks.value = second;
          await t.pump();
          locks.value = first;
        } else {
          first.profileChanged();
          await first.authenticate(AppLockAction.open);
        }
        await t.pumpAndSettle();
        expect(expired, findsOneWidget);
        controller.setForeground(false);
        addTearDown(() {
          locks.dispose();
          first.dispose();
          second.dispose();
        });
      },
    );
  }
  for (final reason in [
    'refresh',
    'foreground',
    'offline',
    'auth',
    'reconnect',
    'clock',
    'cover',
    'tab',
    'owner',
  ]) {
    testWidgets('exact open observation expires after $reason', (t) async {
      final visible = ValueNotifier(true);
      await init(t, visible: visible);
      final tabs = DefaultTabController.of(t.element(entry));
      await open(t);
      switch (reason) {
        case 'refresh':
          await controller.refresh();
        case 'foreground':
          controller.setForeground(false);
          controller.setForeground(true);
        case 'offline':
          controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        case 'auth':
          gateway.denied = true;
          await controller.refresh();
        case 'reconnect':
          await controller.activate(profile);
        case 'clock':
          await t.pump(const Duration(minutes: 2, seconds: 1));
        case 'cover':
          navigator.currentState!.push<void>(
            MaterialPageRoute(builder: (_) => const Text('Cover')),
          );
          navigator.currentState!.pop();
        case 'tab':
          tabs.animateTo(1);
          tabs.animateTo(0);
        case 'owner':
          visible.value = false;
      }
      await t.pumpAndSettle();
      expect(expired, findsOneWidget);
      expect(find.text('Start VM'), findsNothing);
      controller.setForeground(false);
    });
  }
  testWidgets(
    'retained Overview callback cannot open after observation replacement or tab change',
    (t) async {
      await init(t);
      await t.ensureVisible(entry);
      final stale = t.widget<OutlinedButton>(entry).onPressed!;
      await controller.refresh();
      stale();
      await t.pumpAndSettle();
      expect(
        find.byKey(const Key('guest-power-timeline-report')),
        findsNothing,
      );
      final tabOwner = DefaultTabController.of(t.element(entry));
      final old = t.widget<OutlinedButton>(entry).onPressed!;
      tabOwner.animateTo(1);
      tabOwner.animateTo(0);
      old();
      await t.pumpAndSettle();
      expect(
        find.byKey(const Key('guest-power-timeline-report')),
        findsNothing,
      );
      await open(t);
      controller.setForeground(false);
    },
  );
}
