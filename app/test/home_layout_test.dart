import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Exercise the pinned legacy preference store's optimistic-cache behavior.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/home_layout.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';

class NoVault implements CredentialVault {
  int touches = 0;
  @override
  Future<ApiCredentials?> retrieve(String id) async {
    touches++;
    return null;
  }

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    touches++;
  }

  @override
  Future<void> remove(String id) async {
    touches++;
  }
}

class DelayedRepo extends ProfileRepository {
  DelayedRepo(super.prefs, super.vault);
  final gate = Completer<void>();
  bool fail = false;
  @override
  Future<bool> saveHomeOrder(
    HomePreviewOrder value, {
    required bool Function() authorize,
  }) async {
    await gate.future;
    if (fail) throw StateError('unconfirmed');
    return super.saveHomeOrder(value, authorize: authorize);
  }
}

class _HeldStore extends InMemorySharedPreferencesStore {
  _HeldStore() : super.withData({});
  final entered = Completer<void>();
  final gate = Completer<bool>();
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (!entered.isCompleted) entered.complete();
    return await gate.future && await super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const normal = HomePreviewOrder.nodesWorkloadsStorage;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('all layouts round trip, move by one, and never omit a preview', () {
    expect(
      HomePreviewOrder.values.map((o) => o.sections.join()).toSet(),
      hasLength(6),
    );
    for (final order in HomePreviewOrder.values) {
      expect(HomePreviewOrder.decode(order.name), order);
      expect(order.sections.toSet(), HomePreviewSection.values.toSet());
      for (var i = 1; i < order.sections.length; i++) {
        final section = order.sections[i];
        expect(order.move(section, -1).move(section, 1), order);
      }
      expect(order.move(order.sections.first, -1), order);
      expect(order.move(order.sections.last, 1), order);
      expect(order.move(order.sections.first, 5), order);
    }
    for (final raw in [
      null,
      true,
      ['nodes'],
      'WNS',
      '  nodesWorkloadsStorage ',
      'x' * 10000,
    ]) {
      expect(HomePreviewOrder.decode(raw), normal);
    }
  });
  test(
    'explicit save writes only one enum and reloads without credentials or portable changes',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = NoVault();
      final repo = ProfileRepository(prefs, vault);
      final c = AppController(repository: repo);
      addTearDown(c.dispose);
      final portable = c.displayPreferences;
      final original = c.homeLayoutScope!;
      expect(
        await c.saveHomeOrder(
          HomePreviewOrder.storageNodesWorkloads,
          original,
          authorize: () => true,
        ),
        true,
      );
      expect(c.displayPreferences, portable);
      expect(c.homeOrder, HomePreviewOrder.storageNodesWorkloads);
      expect(
        await c.saveHomeOrder(normal, original, authorize: () => true),
        false,
      );
      expect(prefs.getKeys(), {'ui_home_preview_order_v1'});
      expect(prefs.get('ui_home_preview_order_v1'), 'storageNodesWorkloads');
      final next = AppController(repository: ProfileRepository(prefs, vault));
      addTearDown(next.dispose);
      await next.initialize();
      expect(next.homeOrder, c.homeOrder);
      expect(vault.touches, 0);
    },
  );
  test(
    'unconfirmed storage write leaves the acknowledged order and allows retry',
    () async {
      final repo = DelayedRepo(await SharedPreferences.getInstance(), NoVault())
        ..fail = true
        ..gate.complete();
      final c = AppController(repository: repo);
      addTearDown(c.dispose);
      final scope = c.homeLayoutScope!;
      expect(
        await c.saveHomeOrder(
          HomePreviewOrder.workloadsNodesStorage,
          scope,
          authorize: () => true,
        ),
        false,
      );
      expect(c.homeOrder, normal);
      repo.fail = false;
      expect(
        await c.saveHomeOrder(
          HomePreviewOrder.workloadsNodesStorage,
          c.homeLayoutScope!,
          authorize: () => true,
        ),
        true,
      );
    },
  );
  for (final accepted in [false, true]) {
    test(
      'another controller cannot observe or race the optimistic platform write: $accepted',
      () async {
        final previous = SharedPreferencesStorePlatform.instance;
        final store = _HeldStore();
        SharedPreferencesStorePlatform.instance = store;
        SharedPreferences.resetStatic();
        addTearDown(() {
          SharedPreferencesStorePlatform.instance = previous;
          SharedPreferences.resetStatic();
        });
        final prefs = await SharedPreferences.getInstance();
        final vault = NoVault();
        final c = AppController(repository: ProfileRepository(prefs, vault));
        final other = AppController(
          repository: ProfileRepository(prefs, vault),
        );
        addTearDown(c.dispose);
        addTearDown(other.dispose);
        final stale = other.homeLayoutScope!;
        final first = c.saveHomeOrder(
          HomePreviewOrder.storageNodesWorkloads,
          c.homeLayoutScope!,
          authorize: () => true,
        );
        await store.entered.future;
        expect(
          prefs.getString('ui_home_preview_order_v1'),
          'storageNodesWorkloads',
        );
        expect(other.homeOrder, normal);
        expect(
          await other.saveHomeOrder(
            HomePreviewOrder.workloadsStorageNodes,
            stale,
            authorize: () => true,
          ),
          false,
        );
        store.gate.complete(accepted);
        expect(await first, accepted);
        expect(
          other.homeOrder,
          accepted ? HomePreviewOrder.storageNodesWorkloads : normal,
        );
        if (accepted) {
          expect(
            await other.saveHomeOrder(normal, stale, authorize: () => true),
            false,
          );
        }
        SharedPreferences.resetStatic();
        final restarted = ProfileRepository(
          await SharedPreferences.getInstance(),
          vault,
        );
        expect(restarted.homeOrder, other.homeOrder);
        expect(vault.touches, 0);
      },
    );
  }
  test(
    'overlap, obsolete editor and foreground leave-return cannot dispatch a stale save',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = DelayedRepo(prefs, NoVault());
      final c = AppController(repository: repo);
      addTearDown(c.dispose);
      final first = c.homeLayoutScope!;
      final pending = c.saveHomeOrder(
        HomePreviewOrder.storageWorkloadsNodes,
        first,
        authorize: () => true,
      );
      expect(
        await c.saveHomeOrder(
          HomePreviewOrder.workloadsStorageNodes,
          first,
          authorize: () => true,
        ),
        false,
      );
      c.setForeground(false);
      c.setForeground(true);
      repo.gate.complete();
      expect(await pending, false);
      expect(c.homeOrder, normal);
      expect(prefs.containsKey('ui_home_preview_order_v1'), false);
      expect(
        await c.saveHomeOrder(
          HomePreviewOrder.storageNodesWorkloads,
          c.homeLayoutScope!,
          authorize: () => false,
        ),
        false,
      );
    },
  );
}
