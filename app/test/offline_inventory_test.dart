import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_inventory.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/cached_guests_panel.dart';
import 'package:virthelm/ui/connections_page.dart';
import 'package:virthelm/ui/shell.dart';

class _Vault implements CredentialVault {
  final Map<String, ApiCredentials> values = {};
  int calls = 0;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    calls++;
    values[id] = credentials;
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    calls++;
    return values[id];
  }

  @override
  Future<void> remove(String id) async {
    calls++;
    values.remove(id);
  }
}

class _PausedVault extends _Vault {
  final started = Completer<void>();
  final resume = Completer<void>();
  bool holdStore = false;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    if (holdStore) {
      started.complete();
      await resume.future;
    }
    await super.store(id, credentials);
  }
}

class _HeldSnapshotPreferences implements SharedPreferences {
  _HeldSnapshotPreferences(this.delegate);

  final SharedPreferences delegate;
  final started = Completer<void>();
  final resume = Completer<void>();
  bool holdCountsWrite = false;
  bool rejectErasure = false;
  String? rejectKey;

  bool _isSnapshot(String key) =>
      key.startsWith('offline_counts_v1:') ||
      key.startsWith('offline_inventory_v1:');

  @override
  Object? get(String key) => delegate.get(key);

  @override
  Future<bool> setBool(String key, bool value) => delegate.setBool(key, value);

  @override
  Future<bool> setString(String key, String value) async {
    if (holdCountsWrite && key.startsWith('offline_counts_v1:')) {
      started.complete();
      await resume.future;
    }
    return delegate.setString(key, value);
  }

  @override
  Future<bool> remove(String key) async =>
      (rejectErasure && _isSnapshot(key)) || key == rejectKey
      ? false
      : delegate.remove(key);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const profile = ConnectionProfile(
    id: 'lab',
    name: 'Lab',
    endpoint: 'https://pve.local:8006',
  );
  const credentials = ApiCredentials(
    tokenId: 'operator@pve!mobile',
    secret: 'secret',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Inventory liveInventory(DateTime fetchedAt) => Inventory.fromResources([
    {
      'type': 'node',
      'node': 'node-a',
      'status': 'online',
      'cpu': 0.75,
      'mem': 4096,
      'maxmem': 8192,
      'uptime': 900,
    },
    {
      'type': 'qemu',
      'node': 'node-a',
      'vmid': 101,
      'name': 'private-vm',
      'status': 'running',
      'cpu': 0.5,
      'mem': 2048,
      'maxmem': 4096,
      'disk': 100,
      'maxdisk': 200,
      'tags': 'production;secret-tag',
      'pool': 'private-pool',
      'netin': 12345,
      'netout': 67890,
    },
    {
      'type': 'lxc',
      'node': 'node-a',
      'vmid': 202,
      'name': 'private-ct',
      'status': 'stopped',
      'template': 0,
    },
  ], fetchedAt: fetchedAt);

  test(
    'offline inventory stores only the allowlisted stale identity fields',
    () {
      final now = DateTime.utc(2026, 11, 12, 5);
      final snapshot = OfflineInventorySnapshot.fromInventory(
        liveInventory(now.subtract(const Duration(hours: 2))),
      );
      expect(snapshot, isNotNull);

      final encoded = jsonEncode(snapshot!.toJson());
      expect(encoded, contains('node-a'));
      expect(encoded, contains('private-vm'));
      expect(encoded, contains('101'));
      expect(encoded, isNot(contains('secret-tag')));
      expect(encoded, isNot(contains('private-pool')));
      expect(encoded, isNot(contains('12345')));
      expect(encoded, isNot(contains('"cpu"')));
      expect(encoded, isNot(contains('"mem"')));
      expect(encoded, isNot(contains('"disk"')));

      final decoded = OfflineInventorySnapshot.fromJson(
        jsonDecode(encoded),
        now: now,
      );
      expect(decoded?.nodes.single.name, 'node-a');
      expect(decoded?.guests.length, 2);
      expect(decoded?.guests.first.name, 'private-vm');
      expect(decoded?.runningGuests, 1);
      expect(decoded?.stoppedGuests, 1);
    },
  );

  test(
    'offline inventory rejects stale, future, extra and ambiguous records',
    () {
      final now = DateTime.utc(2026, 11, 12, 5);
      final snapshot = OfflineInventorySnapshot.fromInventory(
        liveInventory(now),
      )!;
      final record = snapshot.toJson();

      expect(
        OfflineInventorySnapshot.fromJson({
          ...record,
          'timestampMs': now
              .subtract(const Duration(hours: 25))
              .millisecondsSinceEpoch,
        }, now: now),
        isNull,
      );
      expect(
        OfflineInventorySnapshot.fromJson({
          ...record,
          'timestampMs': now
              .add(const Duration(seconds: 1))
              .millisecondsSinceEpoch,
        }, now: now),
        isNull,
      );
      expect(
        OfflineInventorySnapshot.fromJson({
          ...record,
          'unexpected': true,
        }, now: now),
        isNull,
      );
      expect(
        OfflineInventorySnapshot.fromJson({...record, 'v': 2}, now: now),
        isNull,
      );

      final guests = List<Map<String, Object>>.from(
        (record['guests'] as List).map(
          (item) => Map<String, Object>.from(item as Map),
        ),
      );
      guests.add({...guests.first, 'name': 'duplicate'});
      expect(
        OfflineInventorySnapshot.fromJson({
          ...record,
          'guests': guests,
        }, now: now),
        isNull,
      );

      final badIdentity = List<Map<String, Object>>.from(
        (record['guests'] as List).map(
          (item) => Map<String, Object>.from(item as Map),
        ),
      );
      badIdentity[0] = {...badIdentity[0], 'name': 'bad\u0000name'};
      expect(
        OfflineInventorySnapshot.fromJson({
          ...record,
          'guests': badIdentity,
        }, now: now),
        isNull,
      );
    },
  );

  test(
    'detailed offline inventory is separate opt-in and purges on edit',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      await repo.save(profile, credentials);
      final snapshot = OfflineInventorySnapshot.fromInventory(
        liveInventory(DateTime.now().toUtc()),
      )!;

      await repo.saveOfflineInventory(profile.id, snapshot);
      expect(repo.offlineInventoryEnabled(profile.id), isFalse);
      expect(repo.readOfflineInventory(profile.id), isNull);

      await repo.setOfflineInventoryEnabled(profile.id, true);
      await repo.saveOfflineInventory(profile.id, snapshot);
      expect(repo.readOfflineInventory(profile.id)?.guests.length, 2);
      expect(repo.offlineOverviewEnabled(profile.id), isFalse);

      await repo.updateConfigurationMetadata(
        const ConnectionProfile(
          id: 'lab',
          name: 'Renamed',
          endpoint: 'https://pve.local:8006',
        ),
      );
      expect(repo.offlineInventoryEnabled(profile.id), isTrue);
      expect(repo.readOfflineInventory(profile.id), isNull);
    },
  );

  test('opt-out and profile deletion erase detailed stale inventory', () async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    await repo.save(profile, credentials);
    final snapshot = OfflineInventorySnapshot.fromInventory(
      liveInventory(DateTime.now().toUtc()),
    )!;

    await repo.setOfflineInventoryEnabled(profile.id, true);
    await repo.saveOfflineInventory(profile.id, snapshot);
    await repo.setOfflineInventoryEnabled(profile.id, false);
    expect(repo.offlineInventoryEnabled(profile.id), isFalse);
    expect(repo.readOfflineInventory(profile.id), isNull);
    expect(prefs.get('offline_inventory_v1:lab'), isNull);

    await repo.setOfflineInventoryEnabled(profile.id, true);
    await repo.saveOfflineInventory(profile.id, snapshot);
    await repo.delete(profile.id);
    expect(repo.offlineInventoryEnabled(profile.id), isFalse);
    expect(repo.readOfflineInventory(profile.id), isNull);
    expect(prefs.get('offline_inventory_v1:lab'), isNull);
  });

  test(
    'controller opt-in saves and opt-out removes a clean live snapshot',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      await repo.save(profile, credentials);
      final controller = AppController(repository: repo);
      addTearDown(controller.dispose);
      controller.active = profile;
      controller.deviceNetworkState = DeviceNetworkState.available;
      controller.inventory = liveInventory(DateTime.now().toUtc());

      await controller.setOfflineInventoryEnabled(true);

      expect(controller.offlineInventoryEnabled, isTrue);
      expect(repo.readOfflineInventory(profile.id)?.guests.length, 2);
      expect(controller.cachedInventory, isNull);
      expect(controller.isInventoryWriteSafe, isTrue);

      await controller.setOfflineInventoryEnabled(false);

      expect(controller.offlineInventoryEnabled, isFalse);
      expect(repo.readOfflineInventory(profile.id), isNull);
    },
  );

  test(
    'foreground startup and resume prune both caches without a network',
    () async {
      var now = DateTime.now().toUtc();
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      await repo.save(profile, credentials);
      await repo.setActive(profile.id);
      await repo.setOfflineInventoryEnabled(profile.id, true);
      await repo.setOfflineOverviewEnabled(profile.id, true);

      final inventory = liveInventory(now.subtract(const Duration(days: 1)));
      final details = OfflineInventorySnapshot.fromInventory(inventory)!;
      final counts = OfflineOverview.fromInventory(inventory);
      const inventoryKey = 'offline_inventory_v1:lab';
      const countsKey = 'offline_counts_v1:lab';
      // Seed past-process values directly rather than going through current save
      // guards. Exact-boundary entries must not appear during a fresh launch.
      await prefs.setString(inventoryKey, jsonEncode(details.toJson()));
      await prefs.setString(countsKey, jsonEncode(counts.toJson()));
      final controller = AppController(
        repository: repo,
        gatewayFactory: (_, _) => throw StateError('No network expected'),
        inventoryClock: () => now,
      );
      addTearDown(controller.dispose);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await controller.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(controller.active?.id, profile.id);
      expect(controller.cachedInventory, isNull);
      expect(prefs.get(inventoryKey), isNull);
      expect(prefs.get(countsKey), isNotNull);

      controller.setForeground(false);
      now = inventory.fetchedAt.add(OfflineOverview.maxAge);
      controller.setForeground(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.cachedOverview, isNull);
      expect(prefs.get(countsKey), isNull);
      expect(repo.offlineInventoryEnabled(profile.id), isTrue);
      expect(repo.offlineOverviewEnabled(profile.id), isTrue);
      expect(controller.isInventoryWriteSafe, isFalse);
    },
  );

  test(
    'pruning preserves a queued refresh and unrelated preferences',
    () async {
      final now = DateTime.now().toUtc();
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      const inventoryKey = 'offline_inventory_v1:lab';
      const countsKey = 'offline_counts_v1:lab';
      const orphanKey = 'offline_counts_v1:removed';
      const untouchedKey = 'ui_test_setting';
      await repo.save(profile, credentials);
      await repo.setOfflineInventoryEnabled(profile.id, true);
      await repo.setOfflineOverviewEnabled(profile.id, true);
      await prefs.setString(inventoryKey, '{malformed');
      await prefs.setBool(countsKey, true);
      await prefs.setString(orphanKey, '{}');
      await prefs.setString(untouchedKey, 'keep');
      final fresh = OfflineInventorySnapshot.fromInventory(liveInventory(now))!;

      final save = repo.saveOfflineInventory(profile.id, fresh);
      final sweep = repo.pruneOfflineCaches(() => now);
      await Future.wait([save, sweep]);
      expect(repo.readOfflineInventory(profile.id, now: now)?.guests.length, 2);
      expect(prefs.get(countsKey), isNull);
      expect(prefs.get(orphanKey), isNull);
      expect(prefs.get(untouchedKey), 'keep');
      expect(repo.offlineOverviewEnabled(profile.id), isTrue);
    },
  );

  test(
    'old cache writes and purges cannot cross a configuration edit',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      await repo.save(profile, credentials);
      await repo.setOfflineInventoryEnabled(profile.id, true);
      await repo.setOfflineOverviewEnabled(profile.id, true);
      final inventory = liveInventory(DateTime.now());
      final details = OfflineInventorySnapshot.fromInventory(inventory)!;
      final counts = OfflineOverview.fromInventory(inventory);
      final oldScope = repo.offlineCacheScope(profile.id);
      bool oldSession() =>
          identical(oldScope, repo.offlineCacheScope(profile.id));
      expect(oldSession(), isTrue);
      final editing = repo.updateConfigurationMetadata(profile);
      final lateDetails = repo.saveOfflineInventory(
        profile.id,
        details,
        canWrite: oldSession,
      );
      final lateCounts = repo.saveOfflineOverview(
        profile.id,
        counts,
        canWrite: oldSession,
      );
      await Future.wait([editing, lateDetails, lateCounts]);
      expect(oldSession(), isFalse);
      expect(repo.readOfflineOverview(profile.id), isNull);
      expect(repo.readOfflineInventory(profile.id), isNull);

      final newScope = repo.offlineCacheScope(profile.id);
      await repo.saveOfflineInventory(profile.id, details);
      await repo.saveOfflineOverview(profile.id, counts);
      await repo.clearOfflineCaches(profile.id, scope: oldScope);
      expect(repo.readOfflineOverview(profile.id), isNotNull);
      expect(repo.readOfflineInventory(profile.id), isNotNull);
      await repo.clearOfflineCaches(profile.id, scope: newScope);
      expect(repo.readOfflineOverview(profile.id), isNull);
      expect(repo.readOfflineInventory(profile.id), isNull);
      expect(repo.offlineOverviewEnabled(profile.id), isTrue);
      expect(repo.offlineInventoryEnabled(profile.id), isTrue);
    },
  );

  test(
    'offline reselection hides rejected snapshots before queued erasure',
    () async {
      const peer = ConnectionProfile(
        id: 'peer',
        name: 'Peer',
        endpoint: 'https://peer.local:8006',
      );
      final prefs = await SharedPreferences.getInstance();
      final vault = _PausedVault();
      final repo = ProfileRepository(prefs, vault);
      final inventory = liveInventory(DateTime.now());
      final details = OfflineInventorySnapshot.fromInventory(inventory)!;
      final counts = OfflineOverview.fromInventory(inventory);
      for (final saved in [profile, peer]) {
        await repo.save(saved, credentials);
        await repo.setOfflineOverviewEnabled(saved.id, true);
        await repo.setOfflineInventoryEnabled(saved.id, true);
        await repo.saveOfflineOverview(saved.id, counts);
        await repo.saveOfflineInventory(saved.id, details);
      }
      final controller = AppController(
        repository: repo,
        gatewayFactory: (_, _) => throw StateError('No network expected'),
      );
      addTearDown(controller.dispose);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await controller.activate(profile);
      expect(controller.cachedOverview, isNotNull);
      expect(controller.cachedInventory, isNotNull);

      // An unrelated queued vault operation holds the platform write queue.
      // Reselecting the same offline profile can still load synchronously.
      vault.holdStore = true;
      final held = repo.save(
        const ConnectionProfile(
          id: 'new',
          name: 'New',
          endpoint: 'https://new.local:8006',
        ),
        credentials,
      );
      await vault.started.future;
      final erasure = repo.clearOfflineCaches(
        profile.id,
        scope: repo.offlineCacheScope(profile.id),
      );
      try {
        expect(prefs.get('offline_counts_v1:lab'), isNotNull);
        expect(prefs.get('offline_inventory_v1:lab'), isNotNull);
        await controller.activate(profile);
        expect(controller.cachedOverview, isNull);
        expect(controller.cachedInventory, isNull);
        expect(controller.isInventoryWriteSafe, isFalse);
        expect(repo.readOfflineOverview(peer.id), isNotNull);
        expect(repo.readOfflineInventory(peer.id), isNotNull);
      } finally {
        vault.resume.complete();
        await held;
        await erasure;
      }
      expect(prefs.get('offline_counts_v1:lab'), isNull);
      expect(prefs.get('offline_inventory_v1:lab'), isNull);
      await repo.saveOfflineOverview(profile.id, counts);
      await repo.saveOfflineInventory(profile.id, details);
      expect(repo.readOfflineOverview(profile.id), isNotNull);
      expect(repo.readOfflineInventory(profile.id), isNotNull);
    },
  );

  test(
    'manual cache clear targets only reviewed profile without changing consent',
    () async {
      const peer = ConnectionProfile(
        id: 'peer',
        name: 'Peer',
        endpoint: 'https://peer.local:8006',
      );
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final data = liveInventory(DateTime.now());
      for (final item in [profile, peer]) {
        await repo.save(item, credentials);
        await repo.setOfflineOverviewEnabled(item.id, true);
        await repo.setOfflineInventoryEnabled(item.id, true);
        await repo.saveOfflineOverview(
          item.id,
          OfflineOverview.fromInventory(data),
        );
        await repo.saveOfflineInventory(
          item.id,
          OfflineInventorySnapshot.fromInventory(data)!,
        );
      }
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (_, _) => throw StateError('Unexpected network'),
      );
      addTearDown(ctl.dispose);
      ctl.profiles = repo.readProfiles();
      ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await ctl.activate(peer);
      final vaultCalls = vault.calls;
      final peerOverview = ctl.cachedOverview;
      final review = ctl.reviewOfflineCacheClear(profile)!;
      final originalKeys = prefs.getKeys();
      final before = {for (final k in originalKeys) k: prefs.get(k)};
      expect(
        await ctl.clearReviewedOfflineCaches(review, routeCurrent: () => true),
        OfflineCacheClearResult.cleared,
      );
      expect(ctl.cachedOverview, same(peerOverview));
      expect(ctl.active?.id, peer.id);
      expect(ctl.reviewOfflineCacheClear(profile), isNot(review));
      expect(
        await ctl.clearReviewedOfflineCaches(review, routeCurrent: () => true),
        OfflineCacheClearResult.expired,
      );
      final after = {for (final k in prefs.getKeys()) k: prefs.get(k)};
      before.remove('offline_counts_v1:lab');
      before.remove('offline_inventory_v1:lab');
      expect(after, before);
      expect(repo.offlineInventoryEnabled(profile.id), true);
      expect(repo.offlineOverviewEnabled(profile.id), true);
      expect(vault.values.keys, containsAll([profile.id, peer.id]));
      final current = ctl.reviewOfflineCacheClear(peer)!;
      expect(
        await ctl.clearReviewedOfflineCaches(current, routeCurrent: () => true),
        OfflineCacheClearResult.cleared,
      );
      expect(ctl.cachedInventory, isNull);
      expect(ctl.cachedOverview, isNull);
      expect(vault.calls, vaultCalls);
    },
  );

  test(
    'manual cache clear rejects configuration ABA and queued route loss',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _PausedVault();
      final repo = ProfileRepository(prefs, vault);
      await repo.save(profile, credentials);
      final ctl = AppController(repository: repo);
      addTearDown(ctl.dispose);
      ctl.profiles = repo.readProfiles();
      final old = ctl.reviewOfflineCacheClear(profile)!;
      await repo.updateConfigurationMetadata(profile);
      expect(
        await ctl.clearReviewedOfflineCaches(old, routeCurrent: () => true),
        OfflineCacheClearResult.expired,
      );
      await repo.setOfflineOverviewEnabled(profile.id, true);
      await repo.saveOfflineOverview(
        profile.id,
        OfflineOverview.fromInventory(liveInventory(DateTime.now())),
      );
      final review = ctl.reviewOfflineCacheClear(profile)!;
      vault.holdStore = true;
      final block = repo.save(
        const ConnectionProfile(
          id: 'hold',
          name: 'Hold',
          endpoint: 'https://hold.local:8006',
        ),
        credentials,
      );
      await vault.started.future;
      var current = true;
      final pending = ctl.clearReviewedOfflineCaches(
        review,
        routeCurrent: () => current,
      );
      current = false;
      vault.resume.complete();
      await block;
      expect(await pending, OfflineCacheClearResult.expired);
      expect(repo.readOfflineOverview(profile.id), isNotNull);
      ctl.setForeground(false);
      ctl.setForeground(true);
      expect(
        await ctl.clearReviewedOfflineCaches(review, routeCurrent: () => true),
        OfflineCacheClearResult.expired,
      );
    },
  );

  for (final failedKey in [
    'offline_counts_v1:lab',
    'offline_inventory_v1:lab',
  ]) {
    test(
      'manual cache clear reports partial failure and attempts both removals: $failedKey',
      () async {
        final prefs = _HeldSnapshotPreferences(
          await SharedPreferences.getInstance(),
        );
        final repo = ProfileRepository(prefs, _Vault());
        await repo.save(profile, credentials);
        final data = liveInventory(DateTime.now());
        await repo.setOfflineOverviewEnabled(profile.id, true);
        await repo.setOfflineInventoryEnabled(profile.id, true);
        await repo.saveOfflineOverview(
          profile.id,
          OfflineOverview.fromInventory(data),
        );
        await repo.saveOfflineInventory(
          profile.id,
          OfflineInventorySnapshot.fromInventory(data)!,
        );
        final ctl = AppController(repository: repo)
          ..profiles = repo.readProfiles();
        addTearDown(ctl.dispose);
        final review = ctl.reviewOfflineCacheClear(profile)!;
        prefs.rejectKey = failedKey;
        expect(
          await ctl.clearReviewedOfflineCaches(
            review,
            routeCurrent: () => true,
          ),
          OfflineCacheClearResult.unconfirmed,
        );
        expect(repo.readOfflineOverview(profile.id), isNull);
        expect(repo.readOfflineInventory(profile.id), isNull);
        expect(prefs.get(failedKey), isNotNull);
        final other = failedKey == 'offline_counts_v1:lab'
            ? 'offline_inventory_v1:lab'
            : 'offline_counts_v1:lab';
        expect(prefs.get(other), isNull);
      },
    );
  }

  testWidgets(
    'manual cache clear review expires under another route; fresh review clears on compact text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final vault = _PausedVault();
      final repo = ProfileRepository(
        await SharedPreferences.getInstance(),
        vault,
      );
      await repo.save(profile, credentials);
      await repo.setOfflineOverviewEnabled(profile.id, true);
      await repo.saveOfflineOverview(
        profile.id,
        OfflineOverview.fromInventory(liveInventory(DateTime.now())),
      );
      final ctl = AppController(repository: repo)
        ..profiles = repo.readProfiles();
      addTearDown(ctl.dispose);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(
              ctx,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ConnectionsPage(controller: ctl),
        ),
      );
      Future<void> openReview() async {
        await tester.tap(find.byKey(const ValueKey('connection-actions-lab')));
        await tester.pumpAndSettle();
        final action = find.byKey(
          const ValueKey('connection-clear-offline-lab'),
        );
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.text('Clear offline data?'), findsOneWidget);
      }

      await openReview();
      vault.holdStore = true;
      final held = repo.save(
        const ConnectionProfile(
          id: 'block',
          name: 'Block',
          endpoint: 'https://block.local:8006',
        ),
        credentials,
      );
      await vault.started.future;
      await tester.tap(find.byKey(const Key('confirm-clear-offline')));
      await tester.pump();
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Cover')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      vault.resume.complete();
      await held;
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirm-clear-offline')), findsNothing);
      expect(repo.readOfflineOverview(profile.id), isNotNull);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await openReview();
      await tester.tap(find.byKey(const Key('confirm-clear-offline')));
      await tester.pumpAndSettle();
      expect(repo.readOfflineOverview(profile.id), isNull);
      expect(find.text('Offline data cleared'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    },
  );

  test('failed erasure stays hidden and only new snapshots recover', () async {
    final delegate = await SharedPreferences.getInstance();
    final prefs = _HeldSnapshotPreferences(delegate);
    final repo = ProfileRepository(prefs, _Vault());
    await repo.save(profile, credentials);
    await repo.setOfflineOverviewEnabled(profile.id, true);
    await repo.setOfflineInventoryEnabled(profile.id, true);
    final inventory = liveInventory(DateTime.now());
    final details = OfflineInventorySnapshot.fromInventory(inventory)!;
    final counts = OfflineOverview.fromInventory(inventory);
    await repo.saveOfflineInventory(profile.id, details);
    prefs.holdCountsWrite = true;
    final oldWrite = repo.saveOfflineOverview(profile.id, counts);
    await prefs.started.future;

    prefs.rejectErasure = true;
    final failure = expectLater(
      repo.clearOfflineCaches(
        profile.id,
        scope: repo.offlineCacheScope(profile.id),
      ),
      throwsStateError,
    );
    prefs.resume.complete();
    await oldWrite;
    await failure;
    expect(delegate.get('offline_counts_v1:lab'), isNotNull);
    expect(delegate.get('offline_inventory_v1:lab'), isNotNull);
    expect(repo.readOfflineOverview(profile.id), isNull);
    expect(repo.readOfflineInventory(profile.id), isNull);

    prefs.holdCountsWrite = false;
    await repo.saveOfflineOverview(profile.id, counts);
    expect(repo.readOfflineOverview(profile.id), isNotNull);
    expect(repo.readOfflineInventory(profile.id), isNull);
    await repo.saveOfflineInventory(profile.id, details);
    expect(repo.readOfflineInventory(profile.id), isNotNull);
  });

  testWidgets(
    'open Home stops showing identities and then counts at their deadlines',
    (tester) async {
      var now = DateTime.utc(2026, 12, 5, 9);
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      await repo.save(profile, credentials);
      await repo.setOfflineInventoryEnabled(profile.id, true);
      await repo.setOfflineOverviewEnabled(profile.id, true);
      final controller = AppController(
        repository: repo,
        inventoryClock: () => now,
      );
      addTearDown(controller.dispose);
      controller.active = profile;
      controller.offlineInventoryEnabled = true;
      controller.offlineOverviewEnabled = true;
      controller.deviceNetworkState = DeviceNetworkState.unavailable;
      controller.cachedInventory = OfflineInventorySnapshot.fromInventory(
        liveInventory(
          now.subtract(
            OfflineInventorySnapshot.maxAge - const Duration(seconds: 4),
          ),
        ),
      );
      controller.cachedOverview = OfflineOverview.fromInventory(
        liveInventory(
          now.subtract(OfflineOverview.maxAge - const Duration(seconds: 8)),
        ),
      );
      const inventoryKey = 'offline_inventory_v1:lab';
      const countsKey = 'offline_counts_v1:lab';
      await prefs.setString(
        inventoryKey,
        jsonEncode(controller.cachedInventory!.toJson()),
      );
      await prefs.setString(
        countsKey,
        jsonEncode(controller.cachedOverview!.toJson()),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: controller,
            builder: (context, _) => ShellPage(controller: controller),
          ),
        ),
      );
      expect(find.text('CACHED INVENTORY'), findsOneWidget);
      expect(find.text('CACHED COUNTS'), findsNothing);

      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));
      expect(controller.cachedInventory, isNull);
      expect(prefs.get(inventoryKey), isNull);
      expect(prefs.get(countsKey), isNotNull);
      expect(find.text('CACHED INVENTORY'), findsNothing);
      expect(find.text('CACHED COUNTS'), findsOneWidget);
      expect(find.text('private-vm'), findsNothing);

      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));
      expect(controller.cachedOverview, isNull);
      expect(prefs.get(countsKey), isNull);
      expect(find.text('CACHED COUNTS'), findsNothing);
      expect(find.text('No live inventory'), findsOneWidget);
    },
  );

  testWidgets(
    'replaced caches survive old deadlines and resume hides expired data',
    (tester) async {
      var now = DateTime.utc(2026, 12, 5, 9);
      final controller = AppController(
        repository: ProfileRepository(
          await SharedPreferences.getInstance(),
          _Vault(),
        ),
        inventoryClock: () => now,
      );
      addTearDown(controller.dispose);
      controller.active = profile;
      controller.deviceNetworkState = DeviceNetworkState.unavailable;
      controller.cachedInventory = OfflineInventorySnapshot.fromInventory(
        liveInventory(
          now.subtract(
            OfflineInventorySnapshot.maxAge - const Duration(seconds: 2),
          ),
        ),
      );
      final fresh = OfflineInventorySnapshot.fromInventory(liveInventory(now));
      controller.cachedInventory = fresh;
      now = now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      expect(controller.cachedInventory, same(fresh));
      controller.setForeground(false);
      now = now.add(const Duration(hours: 25));
      expect(controller.cachedInventory, isNull);
      controller.setForeground(true);
      expect(controller.cachedInventory, isNull);
      controller.cachedOverview = OfflineOverview.fromInventory(
        liveInventory(now.add(const Duration(minutes: 1))),
      );
      expect(controller.cachedOverview, isNull);
      now = now.add(const Duration(minutes: 2));
      expect(controller.cachedOverview, isNull);
    },
  );

  testWidgets('cached Home inventory is visibly stale and non-interactive', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    final controller = AppController(repository: repo);
    addTearDown(controller.dispose);
    controller.active = profile;
    controller.cachedInventory = OfflineInventorySnapshot.fromInventory(
      liveInventory(DateTime.now().toUtc().subtract(const Duration(hours: 1))),
    );
    controller.deviceNetworkState = DeviceNetworkState.unavailable;

    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );

    expect(find.textContaining('CACHED INVENTORY'), findsOneWidget);

    final home = find.byKey(const Key('home-overview-list'));
    final scroll = find
        .descendant(of: home, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('offline-node-node-a')),
      180,
      scrollable: scroll,
    );
    await tester.pumpAndSettle();
    final cachedNodeTile = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const ValueKey('offline-node-node-a')),
        matching: find.byType(InkWell),
      ),
    );
    expect(cachedNodeTile.onTap, isNull);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('offline-guest-qemu-101')),
      180,
      scrollable: scroll,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('offline-guest-qemu-101')),
      findsOneWidget,
    );
    final cachedGuestTile = tester.widget<ListTile>(
      find.descendant(
        of: find.byKey(const ValueKey('offline-guest-qemu-101')),
        matching: find.byType(ListTile),
      ),
    );
    expect(cachedGuestTile.onTap, isNull);
  });

  testWidgets('Guests uses a dedicated cached browser with no live actions', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    final controller = AppController(repository: repo);
    addTearDown(controller.dispose);
    controller.active = profile;
    controller.cachedInventory = OfflineInventorySnapshot.fromInventory(
      liveInventory(DateTime.now().toUtc()),
    );
    controller.deviceNetworkState = DeviceNetworkState.unavailable;

    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.tap(find.text('Guests'));
    await tester.pump();

    expect(find.byKey(const Key('offline-inventory-banner')), findsOneWidget);
    expect(find.byKey(const Key('offline-inventory-search')), findsOneWidget);
    expect(find.byKey(const Key('guest-create-qemu')), findsNothing);
    expect(find.byKey(const Key('guest-create-lxc')), findsNothing);
    final search = find.byKey(const Key('offline-inventory-search'));
    final scroll = find
        .ancestor(of: search, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('offline-guest-qemu-101')),
      180,
      scrollable: scroll,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('offline-guest-qemu-101')),
      findsOneWidget,
    );

    await tester.ensureVisible(search);
    await tester.enterText(search, '202');
    await tester.pump();
    expect(find.byKey(const ValueKey('offline-guest-qemu-101')), findsNothing);
    expect(find.byKey(const ValueKey('offline-guest-lxc-202')), findsOneWidget);
  });

  testWidgets('cached guest details expire without exposing a live route', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();
    // Keep the observation and its expiry on the same clock as tester.pump.
    final now = tester.binding.clock.now;
    final controller = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      inventoryClock: now,
    );
    addTearDown(controller.dispose);
    controller.active = profile;
    controller.offlineInventoryEnabled = true;
    controller.cachedInventory = OfflineInventorySnapshot.fromInventory(
      liveInventory(
        now().toUtc().subtract(
          const Duration(hours: 23, minutes: 59, seconds: 55),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: ShellPage(controller: controller),
      ),
    );
    final nav = find.byType(NavigationBar);
    final bounds = tester.getRect(nav);
    await tester.tapAt(
      Offset(bounds.left + bounds.width * .3, bounds.top + 24),
    );
    await tester.pumpAndSettle();
    final list = find.byKey(const Key('cached-guests-list'));
    final row = find.byKey(const ValueKey('offline-guest-qemu-101'));
    final scroll = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(row, 140, scrollable: scroll);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(row), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    final details = find.byKey(const Key('cached-resource-details'));
    expect(details, findsOneWidget);
    expect(find.textContaining('QEMU • VMID 101'), findsOneWidget);
    expect(find.byKey(const Key('guest-primary-action')), findsNothing);
    final detailScroll = find.descendant(
      of: details,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Node: node-a'),
      130,
      scrollable: detailScroll,
    );
    expect(find.text('Node: node-a'), findsOneWidget);
    expect(find.byTooltip('Refresh'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Cached details unavailable'), findsOneWidget);
    expect(details, findsNothing);
    expect(find.textContaining('QEMU • VMID 101'), findsNothing);
  });

  testWidgets(
    'cached type and search filters stay usable at 320dp / 200% text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final snapshot = OfflineInventorySnapshot(
        fetchedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        nodes: const [],
        guests: [
          for (var i = 0; i < 5000; i++)
            OfflineInventoryGuest(
              node: 'lab-node',
              vmid: 100 + i,
              kind: i.isEven ? 'qemu' : 'lxc',
              name: 'Guest with a descriptive name $i',
              status: 'stopped',
              isTemplate: i == 4999,
            ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: CachedGuestsPanel(snapshot: snapshot, onRefresh: () async {}),
          ),
        ),
      );
      final list = find.byKey(const Key('cached-guests-list'));
      final scroll = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      final templates = find.widgetWithText(ChoiceChip, 'Templates');
      await tester.scrollUntilVisible(templates, 180, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(templates.hitTestable(), findsOneWidget);
      await tester.tap(templates);
      await tester.pumpAndSettle();
      expect(find.text('1 OF 5000 SHOWN'), findsOneWidget);
      final template = find.byKey(const ValueKey('offline-guest-lxc-5099'));
      await tester.scrollUntilVisible(template, 180, scrollable: scroll);
      expect(
        tester
            .widget<ListTile>(
              find.descendant(of: template, matching: find.byType(ListTile)),
            )
            .onTap,
        isNull,
      );
      final search = find.byKey(const Key('offline-inventory-search'));
      await tester.scrollUntilVisible(search, -180, scrollable: scroll);
      await tester.enterText(search, '5098');
      await tester.pumpAndSettle();
      final reset = find.text('Reset cached filters');
      await tester.scrollUntilVisible(reset, 160, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(reset.hitTestable(), findsOneWidget);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(find.text('5000 OF 5000 SHOWN'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cached search does not overwrite live guest search', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(
      repository: ProfileRepository(prefs, _Vault()),
    );
    addTearDown(controller.dispose);
    final live = liveInventory(DateTime.now().toUtc());
    controller.active = profile;
    controller.inventory = live;
    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    await tester.tap(find.text('Guests'));
    await tester.pumpAndSettle();
    final liveSearch = find.byKey(const Key('guest-search'));
    await tester.enterText(liveSearch, 'private-vm');
    controller.cachedInventory = OfflineInventorySnapshot.fromInventory(live);
    controller.inventory = null;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    final cachedSearch = find.byKey(const Key('offline-inventory-search'));
    expect(tester.widget<TextField>(cachedSearch).controller!.text, isEmpty);
    await tester.enterText(cachedSearch, '202');
    await tester.pumpAndSettle();
    controller.inventory = live;
    controller.cachedInventory = null;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(liveSearch).controller!.text, 'private-vm');
    expect(cachedSearch, findsNothing);
  });

  testWidgets('Settings exposes detailed stale cache as a separate opt-in', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    final controller = AppController(repository: repo);
    addTearDown(controller.dispose);
    controller.active = profile;

    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.tap(find.text('Settings'));
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Offline data'),
      180,
      scrollable: find.descendant(
        of: find.byKey(const Key('settings-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('offline-overview-preference')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings-open-offline')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Offline data applies only to this connection.'),
      findsOneWidget,
    );

    expect(
      find.byKey(const Key('offline-overview-preference')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('offline-inventory-preference')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('offline-inventory-preference')),
          )
          .value,
      isFalse,
    );
  });
}
