import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'lab',
  name: 'Test lab',
  endpoint: 'https://lab.example',
);
const _other = ConnectionProfile(
  id: 'other',
  name: 'Other lab',
  endpoint: 'https://other.example',
);
const _credentials = ApiCredentials(
  tokenId: 'reader@pve!test',
  secret: 'fixture',
);

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;
  @override
  Future<void> remove(String id) async {}
}

class _Gateway extends Fake implements PveGateway {
  int calls = 0;
  DateTime now = DateTime.now();
  String name = 'Web';
  Completer<void>? pending;
  String node = 'west';
  bool template = false;
  bool conflictingId = false;
  bool partial = false;

  @override
  Future<String> version() async {
    calls++;
    return '8.4';
  }

  @override
  Future<Inventory> inventory() async {
    calls++;
    await pending?.future;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'east', 'status': 'online'},
      {'type': 'node', 'node': 'west', 'status': 'online'},
      {'type': 'qemu', 'vmid': 101, 'name': 'Web-202', 'node': 'east'},
      {
        'type': 'lxc',
        'vmid': 202,
        'name': name,
        'node': node,
        'template': template,
        if (conflictingId) 'id': 'qemu/202',
      },
      if (partial) {'type': 'qemu'},
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls++;
    const west = StoragePool(id: 'vault', node: 'west', type: 'dir');
    return ReadCollection(
      values: [
        const StoragePool(id: 'vault', node: 'east', type: 'dir'),
        west,
      ],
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
  void close() {}
}

class _LockPlatform extends Fake implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => false;
}

void main() {
  late _Gateway gateway;
  late AppController controller;
  late int initialCalls;
  final placement = find.byKey(const Key('guest-placement-open'));
  final search = find.byKey(const Key('guest-search'));
  Future<void> open(
    WidgetTester tester, {
    bool narrow = false,
    String guestName = 'Web',
    bool template = false,
    bool conflictingId = false,
    ValueNotifier<bool>? showShell,
    ValueNotifier<AppLockController?>? access,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    for (final profile in [_profile, _other]) {
      await repo.save(profile, _credentials);
    }
    gateway = _Gateway()
      ..name = guestName
      ..template = template
      ..conflictingId = conflictingId;
    controller = AppController(
      repository: repo,
      gatewayFactory: (_, _) => gateway,
      inventoryClock: () => gateway.now,
    );
    addTearDown(controller.dispose);
    await controller.activate(_profile);
    initialCalls = gateway.calls;
    if (narrow) {
      tester.view.physicalSize = const Size(320, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: virthelmTheme(Brightness.dark, highContrast: true),
        builder: (context, child) {
          final content = MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
            child: child!,
          );
          return access == null
              ? content
              : ValueListenableBuilder(
                  valueListenable: access,
                  builder: (_, lock, _) =>
                      AppLockScope(lock: lock!, child: content),
                );
        },
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => showShell == null
              ? ShellPage(controller: controller)
              : ValueListenableBuilder(
                  valueListenable: showShell,
                  builder: (_, show, _) => show
                      ? ShellPage(controller: controller)
                      : const SizedBox(),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is NavigationDestination && w.label == 'Guests',
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> explorer(WidgetTester tester) async {
    await tester.ensureVisible(placement);
    await tester.tap(placement);
    await tester.pumpAndSettle();
    expect(find.text('Guest placement'), findsOneWidget);
  }

  testWidgets(
    'connected fixture: completed local transfer and replacement lock do not call the gateway',
    (t) async {
      final lock = AppLockController(_LockPlatform()),
          replacement = AppLockController(_LockPlatform());
      await lock.load();
      await replacement.load();
      final access = ValueNotifier<AppLockController?>(lock);
      addTearDown(() {
        access.dispose();
        lock.dispose();
        replacement.dispose();
      });
      await open(t, access: access);
      final before = gateway.calls;
      final views = find.byKey(const Key('guest-views-button'));
      await t.tap(views);
      await t.pumpAndSettle();
      await t.tap(find.text('Transfer a filter preset'));
      await t.pumpAndSettle();
      await t.tap(find.text('Import'));
      await t.pumpAndSettle();
      Future<void> preview(String name) async {
        await t.enterText(
          find.byKey(const Key('guest-preset-paste')),
          'virthelm:guest-filter:v1/templates/qemu/memory',
        );
        await t.enterText(find.byKey(const Key('guest-preset-name')), name);
        await t.ensureVisible(find.text('Preview import'));
        await t.tap(find.text('Preview import'));
        await t.pumpAndSettle();
      }

      await preview('Saved');
      await t.ensureVisible(find.text('Add saved view'));
      await t.tap(find.text('Add saved view'));
      await t.pumpAndSettle();
      expect(controller.guestSavedViews.single.name, 'Saved');
      await preview('Revoked');
      final stale = t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Add saved view'),
          )
          .onPressed!;
      access.value = replacement;
      await t.pump();
      access.value = lock;
      await t.pump();
      stale();
      await t.pumpAndSettle();
      expect(find.textContaining('Review expired.'), findsOneWidget);
      expect(controller.guestSavedViews.length, 1);
      expect(gateway.calls, before);
      controller.setForeground(false);
    },
  );

  final row = find.byKey(const Key('placement-target-lxc-202'));
  for (final kind in ['lxc', 'qemu']) {
    testWidgets(
      'real 320dp/200% filtered $kind placement opens exact detail with no extra requests',
      (tester) async {
        await open(tester, narrow: true, template: true);
        await tester.enterText(search, kind == 'lxc' ? 'west' : 'east');
        await tester.pumpAndSettle();
        await explorer(tester);
        expect(find.text('1 visible entry'), findsOneWidget);
        expect(
          find.text(kind == 'lxc' ? '1 template' : '0 templates'),
          findsOneWidget,
        );
        final target = kind == 'lxc'
            ? row
            : find.byKey(const Key('placement-target-qemu-101'));
        await tester.scrollUntilVisible(
          target,
          160,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('guest-placement-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.ensureVisible(target);
        expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
        expect(find.text(kind == 'lxc' ? 'east' : 'west'), findsNothing);
        expect(gateway.calls, initialCalls);
        await tester.tap(target);
        await tester.pumpAndSettle();
        final guest = tester.widget<GuestPage>(find.byType(GuestPage)).guest;
        expect(
          guest,
          same(controller.inventory!.guests.singleWhere((g) => g.kind == kind)),
        );
        expect(tester.takeException(), isNull);
        controller.setForeground(false);
      },
    );
  }

  testWidgets(
    'template filter carries into placement; empty search reports zero without reads',
    (tester) async {
      await open(tester, template: true);
      await tester.tap(find.byKey(const Key('guest-filter-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-filter-status-templates')));
      final apply = find.byKey(const Key('guest-filter-apply'));
      await tester.ensureVisible(apply);
      await tester.tap(apply);
      await tester.pumpAndSettle();
      await explorer(tester);
      expect(row, findsOneWidget);
      expect(find.byKey(const Key('placement-target-qemu-101')), findsNothing);
      expect(find.text('1 visible entry'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.enterText(search, 'not in snapshot');
      await tester.pumpAndSettle();
      await explorer(tester);
      expect(find.text('0 visible entries'), findsOneWidget);
      expect(
        find.text('No entries match the current filters.'),
        findsOneWidget,
      );
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  testWidgets('cannot substitute a filtered-out guest at selection handoff', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(search, 'west');
    await tester.pumpAndSettle();
    await explorer(tester);
    Navigator.of(tester.element(row)).pop(controller.inventory!.guests.first);
    await tester.pumpAndSettle();
    expect(find.byType(GuestPage), findsNothing);
    expect(gateway.calls, initialCalls);
    controller.setForeground(false);
  });

  for (final reason in [
    'shell replacement',
    'covered',
    'refresh with moved guest',
    'offline',
    'lock replacement',
    'deadline',
    'profile switch',
    'background',
  ]) {
    testWidgets('placement retires earlier callbacks after $reason', (
      tester,
    ) async {
      final show = ValueNotifier(true);
      final lock = AppLockController(_LockPlatform());
      final other = AppLockController(_LockPlatform());
      await lock.load();
      await other.load();
      final access = ValueNotifier<AppLockController?>(lock);
      addTearDown(() {
        show.dispose();
        access.dispose();
        lock.dispose();
        other.dispose();
      });
      await open(tester, showShell: show, access: access);
      await explorer(tester);
      final invoke = tester.widget<OutlinedButton>(row).onPressed!;
      switch (reason) {
        case 'shell replacement':
          show.value = false;
          await tester.pump();
          show.value = true;
          await tester.pump();
        case 'covered':
          final nav = Navigator.of(tester.element(row));
          nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
          nav.pop();
        case 'refresh with moved guest':
          gateway.node = 'east';
          await controller.refresh();
        case 'offline':
          controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        case 'lock replacement':
          access.value = other;
          await tester.pump();
          access.value = lock;
          await tester.pump();
        case 'deadline':
          await tester.pump(const Duration(minutes: 2, seconds: 1));
        case 'profile switch':
          await controller.activate(_other);
        case 'background':
          controller.setForeground(false);
          controller.setForeground(true);
      }
      await tester.pumpAndSettle();
      final calls = gateway.calls;
      invoke();
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(find.text('Placement review expired'), findsOneWidget);
      expect(gateway.calls, calls);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    });
  }
  testWidgets(
    'retained launch callback cannot open after search edit and undo or when tab hidden',
    (tester) async {
      await open(tester);
      final launch = tester.widget<TextButton>(placement).onPressed!;
      await tester.enterText(search, 'west');
      await tester.pump();
      await tester.enterText(search, '');
      await tester.pump();
      launch();
      await tester.pumpAndSettle();
      expect(find.text('Guest placement'), findsNothing);
      final next = tester.widget<TextButton>(placement).onPressed!;
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is NavigationDestination && w.label == 'Home',
        ),
      );
      await tester.pumpAndSettle();
      next();
      await tester.pumpAndSettle();
      expect(find.text('Guest placement'), findsNothing);
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );
  testWidgets(
    'a favorite change before repaint cannot reuse a rendered launch',
    (tester) async {
      await open(tester);
      final launch = tester.widget<TextButton>(placement).onPressed!;
      await controller.toggleGuestFavorite(
        controller.inventory!.guests.first,
        expectedProfileId: _profile.id,
      );
      launch();
      await tester.pumpAndSettle();
      expect(find.text('Guest placement'), findsNothing);
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  for (final aba in [false, true]) {
    testWidgets(
      'synchronous shell tab change before returning from placement blocks details, ABA: $aba',
      (tester) async {
        await open(tester);
        final changeTab = tester
            .widget<NavigationBar>(find.byType(NavigationBar))
            .onDestinationSelected!;
        await explorer(tester);
        tester.widget<OutlinedButton>(row).onPressed!();
        changeTab(0);
        if (aba) changeTab(1);
        await tester.pumpAndSettle();
        expect(find.byType(GuestPage), findsNothing);
        expect(gateway.calls, initialCalls);
        controller.setForeground(false);
      },
    );
  }
  testWidgets('incident navigation in the choice handoff wins before repaint', (
    tester,
  ) async {
    await open(tester);
    await explorer(tester);
    tester.widget<OutlinedButton>(row).onPressed!();
    controller.requestIncidentCenter();
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      3,
    );
    expect(find.byType(GuestPage), findsNothing);
    expect(gateway.calls, initialCalls);
    controller.setForeground(false);
  });
  testWidgets(
    'synchronous workspace ABA cannot reuse the launch before a frame',
    (tester) async {
      await open(tester);
      final changeTab = tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!;
      final launch = tester.widget<TextButton>(placement).onPressed!;
      changeTab(0);
      changeTab(1);
      launch();
      await tester.pumpAndSettle();
      expect(find.text('Guest placement'), findsNothing);
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'current scope rechecked between choice and return to guest browser',
    (tester) async {
      await open(tester);
      await explorer(tester);
      tester.widget<OutlinedButton>(row).onPressed!();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(gateway.calls, initialCalls);
      controller.setForeground(false);
    },
  );
  testWidgets('conflicting declared IDs do not offer placement', (
    tester,
  ) async {
    await open(tester, conflictingId: true);
    expect(placement, findsNothing);
    expect(gateway.calls, initialCalls);
    controller.setForeground(false);
  });
}
