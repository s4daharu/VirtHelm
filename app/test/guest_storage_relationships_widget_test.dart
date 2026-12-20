import 'dart:async';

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
import 'package:virthelm/ui/foreground_route_observer.dart';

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
  String kind = 'qemu', mode = 'exact', versionName = '9.2';
  DateTime now = DateTime.utc(2026, 12, 19);
  bool denied = false;
  Completer<void>? pending;
  @override
  Future<String> version() async {
    calls++;
    return versionName;
  }

  @override
  Future<Inventory> inventory() async {
    calls++;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'alpha', 'status': 'online'},
      {'type': 'node', 'node': 'beta', 'status': 'online'},
      {
        'type': kind,
        'node': 'alpha',
        'vmid': 101,
        'name': 'Example',
        'status': 'running',
      },
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls++;
    return ReadCollection(
      values: [
        if (mode != 'peer')
          const StoragePool(node: 'alpha', id: 'data', type: 'dir'),
        const StoragePool(node: 'beta', id: 'data', type: 'dir'),
        if (mode == 'malformedRoster')
          const StoragePool(node: 'alpha', id: 'unrelated-', type: 'dir'),
        if (mode == 'duplicate')
          const StoragePool(node: 'alpha', id: 'data', type: 'dir'),
        if (mode == 'alias')
          const StoragePool(node: 'alpha', id: 'DATA', type: 'dir'),
      ],
      failedNodes: mode == 'partial' ? 1 : 0,
    );
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls++;
    return ReadCollection(values: []);
  }

  @override
  Future<GuestConfiguration> guestConfiguration(Guest guest) async {
    calls++;
    if (pending case final p?) await p.future;
    if (denied) throw const PveFailure('Denied', status: 403);
    if (mode == 'kind') {
      return GuestConfiguration.fromApi({
        'rootfs': 'data:subvol-101-disk-0',
      }, kind: 'lxc');
    }
    if (mode == 'echo') {
      return GuestConfiguration.fromApi({
        'scsi0': 'data:vm-101-disk-0',
        'node': 'beta',
      }, kind: 'qemu');
    }
    return GuestConfiguration.fromApi(
      guest.kind == 'qemu'
          ? {'scsi0': 'data:vm-101-disk-0,size=8G'}
          : {'rootfs': 'data:subvol-101-disk-0,size=8G'},
      kind: guest.kind,
    );
  }

  @override
  void close() {}
}

void main() {
  late Gateway api;
  late AppController c;
  final navigator = GlobalKey<NavigatorState>();
  final load = find.byKey(const Key('guest-load-configuration'));
  final entry = find.byKey(const Key('guest-storage-relationships-entry'));
  final report = find.byKey(const Key('guest-storage-relationships-report'));
  final locks = ValueNotifier<AppLockController?>(null);
  Future<void> init(
    WidgetTester t, {
    String kind = 'qemu',
    String mode = 'exact',
    String version = '9.2',
    bool narrow = false,
    bool stamped = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      Vault(),
    );
    await repo.save(profile, credential);
    api = Gateway()
      ..kind = kind
      ..mode = mode
      ..versionName = version;
    c = AppController(
      repository: repo,
      gatewayFactory: (_, _) => api,
      inventoryClock: () => api.now,
    );
    await c.activate(profile);
    addTearDown(c.dispose);
    if (narrow) {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 840);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
    }
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [if (stamped) ForegroundRouteObserver()],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
          child: ValueListenableBuilder(
            valueListenable: locks,
            builder: (_, lock, _) =>
                lock == null ? child! : AppLockScope(lock: lock, child: child!),
          ),
        ),
        home: GuestPage(
          controller: c,
          guest: c.inventory!.guests.single,
          profileId: profile.id,
          generation: c.connectionGeneration,
        ),
      ),
    );
    await t.pumpAndSettle();
    final tabs = DefaultTabController.of(t.element(find.byType(TabBar)));
    tabs.animateTo(2);
    await t.pumpAndSettle();
  }

  Future<void> read(WidgetTester t) async {
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    await t.ensureVisible(entry);
    await t.tap(entry);
    await t.pumpAndSettle();
    expect(report, findsOneWidget);
  }

  for (final kind in ['qemu', 'lxc']) {
    testWidgets(
      'Configuration $kind exact loaded scopes render only slot/pool at 320dp 200% with no requests',
      (t) async {
        await init(t, kind: kind, narrow: true);
        final before = api.calls;
        await read(t);
        expect(api.calls, before + 1);
        await open(t);
        expect(api.calls, before + 1);
        final slot = find.text(kind == 'qemu' ? 'scsi0' : 'rootfs');
        await t.scrollUntilVisible(
          slot,
          120,
          scrollable: find
              .descendant(of: report, matching: find.byType(Scrollable))
              .first,
        );
        expect(slot, findsOneWidget);
        expect(find.text('data'), findsOneWidget);
        expect(find.textContaining('101-disk'), findsNothing);
        expect(find.textContaining('size='), findsNothing);
        expect(t.takeException(), isNull);
        c.setForeground(false);
      },
    );
  }
  for (final state in [
    'peer',
    'partial',
    'alias',
    'version',
    'duplicate',
    'malformedRoster',
    'kind',
    'echo',
  ]) {
    testWidgets('no matches drawn for $state', (t) async {
      await init(t, mode: state, version: state == 'version' ? '10.0' : '8.4');
      await read(t);
      expect(entry, findsNothing);
      expect(report, findsNothing);
      c.setForeground(false);
    });
  }
  testWidgets('cover and return cannot revive a reviewed report', (t) async {
    await init(t);
    await read(t);
    await open(t);
    final before = api.calls;
    navigator.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Cover'))),
    );
    await t.pumpAndSettle();
    navigator.currentState!.pop();
    await t.pumpAndSettle();
    expect(report, findsNothing);
    expect(find.text('Storage review expired'), findsOneWidget);
    navigator.currentState!.pop();
    await t.pumpAndSettle();
    expect(entry, findsNothing);
    expect(api.calls, before);
    c.setForeground(false);
  });
  testWidgets(
    'refresh denial withholds previous configuration; foreground and expiry retire report',
    (t) async {
      await init(t);
      await read(t);
      api.denied = true;
      await read(t);
      expect(entry, findsNothing);
      api.denied = false;
      await read(t);
      await open(t);
      await t.pump(const Duration(minutes: 10));
      await t.pumpAndSettle();
      expect(report, findsNothing);
      c.setForeground(false);
    },
  );

  for (final reason in [
    'foreground',
    'offline',
    'refresh',
    'tab',
    'lock',
    'owner',
    'coverRapid',
  ]) {
    testWidgets('open report cannot revive across $reason', (t) async {
      final first = AppLockController(TestLock()),
          second = AppLockController(TestLock());
      await first.load();
      await second.load();
      await first.authenticate(AppLockAction.open);
      await second.authenticate(AppLockAction.open);
      locks.value = first;
      await init(t);
      await read(t);
      final tabs = DefaultTabController.of(t.element(entry));
      await open(t);
      final before = api.calls;
      switch (reason) {
        case 'foreground':
          c.setForeground(false);
          c.setForeground(true);
        case 'offline':
          c.setDeviceNetworkState(DeviceNetworkState.unavailable);
        case 'refresh':
          await c.refresh();
        case 'tab':
          tabs.animateTo(3);
          tabs.animateTo(2);
        case 'lock':
          first.profileChanged();
          await first.authenticate(AppLockAction.open);
        case 'owner':
          locks.value = second;
        case 'coverRapid':
          navigator.currentState!.push<void>(
            MaterialPageRoute(builder: (_) => const SizedBox()),
          );
          navigator.currentState!.pop();
      }
      await t.pumpAndSettle();
      expect(report, findsNothing);
      expect(find.text('Storage review expired'), findsOneWidget);
      if (reason != 'refresh' && reason != 'foreground') {
        expect(api.calls, before);
      }
      c.setForeground(false);
      await t.pumpWidget(const SizedBox());
      locks.value = null;
      first.dispose();
      second.dispose();
    });
  }
  testWidgets(
    'a late configuration read after leaving and returning cannot arm review',
    (t) async {
      await init(t);
      final before = api.calls;
      api.pending = Completer<void>();
      final tabs = DefaultTabController.of(t.element(load));
      await t.ensureVisible(load);
      await t.tap(load);
      await t.pump();
      tabs.animateTo(3);
      tabs.animateTo(2);
      api.pending!.complete();
      await t.pumpAndSettle();
      expect(entry, findsNothing);
      expect(api.calls, before + 1);
      await read(t);
      expect(entry, findsOneWidget);
      c.setForeground(false);
    },
  );
  testWidgets(
    'a cover immediately popped cannot leave the old source callback armed',
    (t) async {
      await init(t);
      await read(t);
      final before = api.calls;
      final old = t.widget<OutlinedButton>(entry).onPressed!;
      navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const SizedBox()),
      );
      navigator.currentState!.pop();
      await t.pumpAndSettle();
      old();
      await t.pumpAndSettle();
      expect(report, findsNothing);
      expect(entry, findsNothing);
      expect(api.calls, before);
      c.setForeground(false);
    },
  );
  for (final event in ['popup', 'tab']) {
    testWidgets(
      'stale Load and review callbacks cannot survive same-frame $event ABA',
      (t) async {
        await init(t);
        await read(t);
        final before = api.calls;
        final oldLoad = t.widget<FilledButton>(load).onPressed!,
            oldReview = t.widget<OutlinedButton>(entry).onPressed!;
        final ctx = t.element(load);
        if (event == 'popup') {
          navigator.currentState!.push<void>(
            RawDialogRoute<void>(
              pageBuilder: (_, _, _) => const SizedBox(),
              transitionDuration: Duration.zero,
            ),
          );
          navigator.currentState!.pop();
        } else {
          final tabs = DefaultTabController.of(ctx);
          tabs.animateTo(3);
          tabs.animateTo(2);
        }
        oldLoad();
        oldReview();
        await t.pumpAndSettle();
        expect(report, findsNothing);
        expect(entry, findsNothing);
        expect(api.calls, before);
        await read(t);
        expect(entry, findsOneWidget);
        c.setForeground(false);
      },
    );
  }
  testWidgets('zero-duration source popup retires an in-flight config read', (
    t,
  ) async {
    await init(t);
    api.pending = Completer<void>();
    final before = api.calls;
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pump();
    navigator.currentState!.push<void>(
      RawDialogRoute<void>(
        pageBuilder: (_, _, _) => const SizedBox(),
        transitionDuration: Duration.zero,
      ),
    );
    navigator.currentState!.pop();
    api.pending!.complete();
    await t.pumpAndSettle();
    expect(api.calls, before + 1);
    expect(entry, findsNothing);
    c.setForeground(false);
  });
  testWidgets(
    'without an observed navigator ordinary configuration works, review is withheld',
    (t) async {
      await init(t, stamped: false);
      final before = api.calls;
      await read(t);
      expect(api.calls, before + 1);
      expect(find.text('Refresh configuration'), findsOneWidget);
      expect(entry, findsNothing);
      c.setForeground(false);
    },
  );
}
