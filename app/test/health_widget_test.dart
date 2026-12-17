import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/settings_page.dart';

const _profile = ConnectionProfile(
  id: 'private-profile',
  name: 'Private lab',
  endpoint: 'https://example.invalid',
);
const _other = ConnectionProfile(
  id: 'other-profile',
  name: 'Other lab',
  endpoint: 'https://other.invalid',
);

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      const ApiCredentials(tokenId: 'reader@pve!test', secret: 'fixture');
  @override
  Future<void> remove(String id) async {}
}

class _InventoryGateway extends Fake implements PveGateway {
  int reads = 0;
  Completer<Inventory>? pending;
  bool malformed = false;
  bool duplicate = false;
  bool rejected = false;
  DateTime now = DateTime.now();

  @override
  Future<String> version() async => '8.4';

  @override
  Future<Inventory> inventory() async {
    reads++;
    if (rejected) throw const PveFailure('Access rejected.', status: 401);
    if (pending != null) return pending!.future;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'private-node', 'status': 'online'},
      {
        'type': 'node',
        'node': duplicate ? 'private-node' : 'standby',
        'status': 'offline',
      },
      {
        'type': 'qemu',
        'vmid': 123,
        'name': 'private-guest',
        'node': 'private-node',
        'status': 'running',
      },
      {
        'type': 'lxc',
        'vmid': 124,
        'node': 'private-node',
        'template': 1,
        'status': 'stopped',
      },
      if (malformed) {'type': 'qemu'},
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection(values: []);
  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: []);
  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.s4daharu.virthelm/health_widget');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _InventoryGateway gateway;
  late AppController controller;
  late List<MethodCall> calls;
  late bool acknowledge;
  Completer<bool>? reply;

  Future<void> setup() async {
    SharedPreferences.setMockInitialValues({});
    final repository = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    for (final profile in [_profile, _other]) {
      await repository.save(
        profile,
        const ApiCredentials(tokenId: 'reader@pve!test', secret: 'fixture'),
      );
    }
    calls = [];
    acknowledge = true;
    reply = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'publish' && reply != null) return reply!.future;
      return acknowledge;
    });
    gateway = _InventoryGateway();
    controller = AppController(
      repository: repository,
      gatewayFactory: (_, _) => gateway,
      inventoryClock: () => gateway.now,
    );
    addTearDown(() {
      controller.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    await controller.activate(_profile);
  }

  void enable() => controller.setHealthWidgetEnabled(
    true,
    expectedSession: controller.healthWidgetSession,
  );

  test(
    'explicit opt-in sends only visible counts, never identifiers or templates',
    () async {
      await setup();
      expect(controller.healthWidgetEnabled, isFalse);
      expect(calls, isEmpty);
      enable();
      await pumpEventQueue();
      expect(controller.healthWidgetEnabled, isTrue);
      expect(calls.single.method, 'publish');
      expect(calls.single.arguments, {
        'observedAtMs': gateway.now.millisecondsSinceEpoch,
        'onlineNodes': 1,
        'totalNodes': 2,
        'runningGuests': 1,
        'totalGuests': 1,
      });
      expect(gateway.reads, 1);
      controller.setForeground(false);
      expect(calls, hasLength(1));
      controller.setHealthWidgetEnabled(false, expectedSession: null);
      await pumpEventQueue();
      expect(calls.last.method, 'clear');
      expect(calls.last.arguments, isNull);
      expect(controller.healthWidgetEnabled, isFalse);
      expect(gateway.reads, 1);
    },
  );

  test(
    'same-profile reconnect revokes consent and rejects a stale switch callback',
    () async {
      await setup();
      final old = controller.healthWidgetSession;
      enable();
      await controller.activate(_profile);
      controller.setHealthWidgetEnabled(true, expectedSession: old);
      expect(controller.healthWidgetEnabled, isFalse);
      expect(calls.map((c) => c.method), ['publish', 'clear']);
    },
  );

  test('late update cannot republish after profile switch', () async {
    await setup();
    reply = Completer<bool>();
    enable();
    final pending = gateway.pending = Completer<Inventory>();
    final previous = controller.refresh();
    final oldInventory = controller.inventory!;
    gateway.pending = null;
    await controller.activate(_other);
    pending.complete(oldInventory);
    reply!.complete(false);
    await previous;
    await pumpEventQueue();
    expect(calls.map((c) => c.method), ['publish', 'clear']);
    expect(controller.healthWidgetEnabled, isFalse);
    expect(controller.healthWidgetError, isNull);
  });

  test(
    'opt-out clears immediately during refresh and prevents later publication',
    () async {
      await setup();
      enable();
      final pending = gateway.pending = Completer<Inventory>();
      final progress = controller.refresh();
      controller.setHealthWidgetEnabled(false, expectedSession: null);
      expect(calls.last.method, 'clear');
      pending.complete(controller.inventory!);
      await progress;
      expect(calls.map((c) => c.method), ['publish', 'clear']);
    },
  );

  test(
    'network loss, rejection, and malformed data revoke the summary',
    () async {
      await setup();
      enable();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      expect(calls.last.method, 'clear');
      expect(controller.healthWidgetEnabled, isFalse);
      expect(controller.healthWidgetSession, isNull);
      controller.setDeviceNetworkState(DeviceNetworkState.available);
      await pumpEventQueue();
      enable();
      gateway.rejected = true;
      await controller.refresh();
      expect(calls.last.method, 'clear');
      expect(controller.healthWidgetEnabled, isFalse);
      gateway.rejected = false;
      await controller.refresh();
      enable();
      gateway.malformed = true;
      await controller.refresh();
      expect(calls.map((c) => c.method), [
        'publish',
        'clear',
        'publish',
        'clear',
        'publish',
        'clear',
      ]);
      expect(controller.healthWidgetEnabled, isFalse);
      expect(controller.healthWidgetSession, isNull);
    },
  );

  test(
    'stale inventory cannot be shared; fresh refresh updates once',
    () async {
      await setup();
      gateway.now = gateway.now.add(const Duration(minutes: 3));
      enable();
      expect(calls, isEmpty);
      await controller.refresh();
      enable();
      gateway.now = gateway.now.add(const Duration(minutes: 1));
      await controller.refresh();
      await pumpEventQueue();
      expect(calls.map((c) => c.method), ['publish', 'publish']);
      expect(
        calls.last.arguments['observedAtMs'],
        gateway.now.millisecondsSinceEpoch,
      );
    },
  );

  test('a read spanning background cannot be published at unlock', () async {
    await setup();
    enable();
    final original = controller.inventory!;
    final pending = gateway.pending = Completer<Inventory>();
    final inFlight = controller.refresh();
    controller.setForeground(false);
    pending.complete(original);
    await inFlight;
    final second = gateway.pending = Completer<Inventory>();
    controller.setForeground(true);
    await pumpEventQueue();
    expect(calls, hasLength(1));
    second.complete(original);
    await pumpEventQueue();
    expect(calls.map((c) => c.method), ['publish', 'publish']);
  });

  test(
    'unverified TLS cannot supply a widget; deleting a profile clears it',
    () async {
      await setup();
      enable();
      await controller.deleteProfile(_profile.id);
      expect(controller.healthWidgetEnabled, isFalse);
      expect(calls.last.method, 'clear');
      await controller.activate(
        const ConnectionProfile(
          id: 'other-profile',
          name: 'Other lab',
          endpoint: 'https://other.invalid',
          allowInvalidCertificates: true,
        ),
      );
      expect(controller.healthWidgetSession, isNull);
      enable();
      expect(calls.map((c) => c.method), ['publish', 'clear']);
    },
  );

  test(
    'duplicate node records revoke sharing rather than double-counting',
    () async {
      await setup();
      enable();
      gateway.duplicate = true;
      await controller.refresh();
      expect(controller.healthWidgetSession, isNull);
      expect(controller.healthWidgetEnabled, isFalse);
      expect(calls.map((c) => c.method), ['publish', 'clear']);
    },
  );

  test('native publication failure clears and reports the error', () async {
    await setup();
    acknowledge = false;
    enable();
    await pumpEventQueue();
    expect(controller.healthWidgetEnabled, isFalse);
    expect(controller.healthWidgetError, isNotNull);
    expect(calls.map((c) => c.method), ['publish', 'clear']);
  });

  testWidgets('session opt-in is accessible in Refresh & Home at 200%', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await setup();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: AnimatedBuilder(
            animation: controller,
            builder: (_, _) =>
                SettingsTab(controller: controller, selected: true),
          ),
        ),
      ),
    );
    final home = find.byKey(const Key('settings-open-home'));
    await tester.ensureVisible(home);
    await tester.pumpAndSettle();
    await tester.tap(home);
    await tester.pumpAndSettle();
    final control = find.byKey(const Key('health-widget-preference'));
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    expect(tester.getSize(control).height, greaterThanOrEqualTo(48));
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(controller.healthWidgetEnabled, isTrue);
    expect(calls.single.method, 'publish');
    expect(tester.takeException(), isNull);
    controller.setForeground(false);
  });
}
