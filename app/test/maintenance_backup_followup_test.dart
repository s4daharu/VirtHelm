import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/node_maintenance_page.dart';
import 'package:virthelm/ui/node_page.dart';

const profile = ConnectionProfile(
  id: 'fixture',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const credentials = ApiCredentials(
  tokenId: 'fixture@pve!read',
  secret: 'synthetic',
);

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => credentials;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _Gateway implements PveGateway, ClusterStatusGateway {
  DateTime now = DateTime.utc(2026, 12, 19, 8);
  late DateTime fetchedAt = now;
  int mode = 0;
  String? reportedId;
  bool includeDuplicate = false;
  Completer<void>? storageStarted;
  Completer<void>? storageGate;
  List<String> storageIds = ['store-a', 'store-b'];
  String node = 'alpha';
  Completer<GuestBackupArchiveInventory>? pending;
  final calls = <String>[];
  @override
  Future<String> version() async => '9.2.0';
  @override
  Future<Inventory> inventory() async => Inventory.fromResources([
    {'type': 'node', 'node': 'alpha', 'status': 'online'},
    {'type': 'node', 'node': 'beta', 'status': 'online'},
    {
      'type': 'qemu',
      'vmid': 101,
      'node': node,
      'name': 'Example VM',
      if (reportedId != null) 'id': reportedId,
      'status': 'running',
    },
    {
      'type': 'lxc',
      'vmid': 102,
      'node': 'alpha',
      'name': 'Template',
      'template': 1,
      'status': 'stopped',
    },
    if (includeDuplicate)
      {'type': 'lxc', 'vmid': 101, 'node': 'beta', 'status': 'running'},
  ], fetchedAt: fetchedAt);
  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    storageStarted?.complete();
    if (storageGate case final gate?) await gate.future;
    return ReadCollection(
      values: [
        for (final id in storageIds)
          StoragePool(
            node: 'alpha',
            id: id,
            type: 'dir',
            enabled: true,
            active: true,
            contentTypes: const ['backup'],
          ),
        const StoragePool(
          node: 'beta',
          id: 'other',
          type: 'dir',
          enabled: true,
          active: true,
          contentTypes: ['backup'],
        ),
      ],
    );
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: const []);
  @override
  Future<ClusterStatusObservation> clusterStatus() async =>
      ClusterStatusObservation.fromRows(const []);
  @override
  Future<GuestBackupArchiveInventory> guestBackupArchives(
    Guest guest,
    String storage,
  ) async {
    calls.add('${guest.node}/${guest.kind}/${guest.vmid}/$storage');
    if (pending case final gate?) return gate.future;
    if (mode == 1) throw const PveFailure('private detail', status: 403);
    return GuestBackupArchiveInventory(
      storage: storage,
      ignoredRecords: mode == 2 ? 1 : 0,
      archives: (mode == 3 || mode == 4)
          ? [
              GuestBackupArchive(
                node: guest.node,
                vmid: guest.vmid,
                kind: guest.kind,
                storage: storage,
                volid: mode == 4
                    ? '$storage:backup/vm/999/vzdump-qemu-101-foo.vma'
                    : '$storage:backup/vzdump-qemu-101-2026_12_18-01_00_00.vma.zst',
                createdAt: DateTime.utc(2026, 12, 18, 1),
              ),
            ]
          : [],
    );
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw StateError('Unexpected call ${i.memberName}');
}

class _Controller extends AppController {
  _Controller(_Gateway gateway, ProfileRepository repo)
    : super(
        repository: repo,
        gatewayFactory: (_, _) => gateway,
        inventoryClock: () => gateway.now,
      );
  bool block = false;
  @override
  bool isGuestActionBlocked(Guest guest) =>
      (block && guest.vmid == 101) || super.isGuestActionBlocked(guest);
}

Future<_Controller> _make(_Gateway g) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  if (repo.readProfiles().isEmpty) await repo.save(profile, credentials);
  final c = _Controller(g, repo);
  await c.initialize();
  return c;
}

Widget _node(AppController c) => NodePage(
  controller: c,
  node: c.inventory!.nodes.first,
  profileId: c.active!.id,
  generation: c.connectionGeneration,
);

Future<void> _mount(
  WidgetTester t,
  AppController c, {
  GlobalKey<NavigatorState>? nav,
  ValueNotifier<AppController>? owner,
  bool large = false,
  ValueNotifier<AppController?>? launcher,
  void Function(VoidCallback)? captureLauncher,
}) async {
  if (large) {
    t.view.physicalSize = const Size(320, 840);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }
  await t.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(
          ctx,
        ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
        child: child!,
      ),
      home: launcher != null
          ? ValueListenableBuilder<AppController?>(
              valueListenable: launcher,
              builder: (_, x, _) => x == null ? const Scaffold() : _node(x),
            )
          : large
          ? _node(c)
          : const Scaffold(),
    ),
  );
  if (large || launcher != null) {
    await t.pumpAndSettle();
    final menu = find.byKey(const Key('node-section-menu'));
    if (menu.evaluate().isNotEmpty) {
      await t.tap(menu);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('node-section-2')));
    } else {
      await t.tap(find.byKey(const Key('node-inspect-tab')));
    }
    await t.pumpAndSettle();
    final launch = find.byKey(const Key('open-node-maintenance-review'));
    await t.scrollUntilVisible(
      launch.hitTestable(),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('node-inspect-list')),
        matching: find.byType(Scrollable),
      ),
    );
    captureLauncher?.call(t.widget<ListTile>(launch).onTap!);
    await t.tap(launch);
    await t.pumpAndSettle();
    return;
  }
  final n =
      nav?.currentState ?? t.state<NavigatorState>(find.byType(Navigator));
  Widget page(AppController x) => NodeMaintenancePage(
    controller: x,
    scope: x.maintenanceReviewScope('alpha')!,
  );
  unawaited(
    n.push(
      NodeMaintenanceRoute(
        builder: (_) => owner == null
            ? page(c)
            : ValueListenableBuilder<AppController>(
                valueListenable: owner,
                builder: (ctx, x, _) => page(x),
              ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _showBackup(WidgetTester t, {bool note = false}) async {
  final list = find
      .descendant(
        of: find.byKey(const Key('maintenance-review-list')),
        matching: find.byType(Scrollable),
      )
      .first;
  final guest = find.text('Example VM');
  await t.scrollUntilVisible(
    guest.hitTestable(),
    160,
    scrollable: list,
    maxScrolls: 80,
  );
  final entry = find.byKey(const Key('maintenance-followup-101'));
  if (entry.evaluate().isEmpty) {
    await t.tap(guest);
    await t.pumpAndSettle();
  }
  expect(entry, findsOneWidget);
  if (note) {
    final dropdown = find.byKey(const Key('maintenance-next-step-101'));
    await t.ensureVisible(dropdown);
    await t.pumpAndSettle();
    await t.tap(dropdown);
    await t.pumpAndSettle();
    await t.tap(find.text('Investigate first').last);
    await t.pumpAndSettle();
  }
  await t.scrollUntilVisible(
    entry.hitTestable(),
    140,
    scrollable: list,
    maxScrolls: 80,
  );
  await t.tap(entry);
  await t.pumpAndSettle();
}

Future<VoidCallback> _readButton(WidgetTester t, String storage) async {
  final b = find.byKey(ValueKey('maintenance-read-$storage'));
  await t.ensureVisible(b);
  await t.pumpAndSettle();
  return t.widget<OutlinedButton>(b).onPressed!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'checklist single-storage follow-up is manual, scoped and returns without altering notes at 320dp/200%',
    (t) async {
      final g = _Gateway();
      final c = await _make(g);
      await _mount(t, c, large: true);
      await _showBackup(t, note: true);
      expect(g.calls, isEmpty);
      expect(find.byKey(const Key('maintenance-read-other')), findsNothing);
      final stale = await _readButton(t, 'store-b');
      stale();
      stale();
      await t.pumpAndSettle();
      expect(g.calls, ['alpha/qemu/101/store-b']);
      expect(
        find.textContaining('No matching archive returned'),
        findsOneWidget,
      );
      g.mode = 1;
      (await _readButton(t, 'store-a'))();
      await t.pumpAndSettle();
      expect(find.textContaining('Access denied'), findsOneWidget);
      expect(find.textContaining('No matching archive returned'), findsNothing);
      expect(find.textContaining('private detail'), findsNothing);
      g.mode = 2;
      (await _readButton(t, 'store-b'))();
      await t.pumpAndSettle();
      expect(
        find.textContaining('Incomplete archive response'),
        findsOneWidget,
      );
      g.mode = 3;
      (await _readButton(t, 'store-a'))();
      await t.pumpAndSettle();
      expect(find.textContaining('2026-12-18 01:00:00 UTC'), findsOneWidget);
      expect(g.calls.length, 4);
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('maintenance-review-list')), findsOneWidget);
      final retained = find.textContaining('Running\nInvestigate first');
      await t.scrollUntilVisible(
        retained,
        130,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('maintenance-review-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(retained, findsOneWidget);
      stale();
      expect(g.calls.length, 4);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    },
  );
  testWidgets(
    'same-frame navigation cover retires even late archive responses',
    (t) async {
      final g = _Gateway();
      final c = await _make(g);
      final nav = GlobalKey<NavigatorState>();
      await _mount(t, c, nav: nav);
      await _showBackup(t);
      final gate = g.pending = Completer();
      final click = await _readButton(t, 'store-a');
      click();
      await t.pump();
      unawaited(
        nav.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold()),
        ),
      );
      nav.currentState!.pop();
      gate.complete(
        const GuestBackupArchiveInventory(storage: 'store-a', archives: []),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('No matching archive returned'), findsNothing);
      click();
      expect(g.calls.length, 1);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    },
  );
  testWidgets(
    'near-expiry inventory and frozen wall clock retire a pending read',
    (t) async {
      final g = _Gateway()..fetchedAt = DateTime.utc(2026, 12, 19, 7, 58, 30);
      final c = await _make(g);
      await _mount(t, c);
      await _showBackup(t);
      final gate = g.pending = Completer();
      final click = await _readButton(t, 'store-a');
      click();
      await t.pump();
      await t.pump(const Duration(seconds: 31));
      gate.complete(
        const GuestBackupArchiveInventory(storage: 'store-a', archives: []),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('No matching archive returned'), findsNothing);
      click();
      expect(g.calls.length, 1);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    },
  );
  testWidgets(
    'refresh moving the guest and same-profile controller replacement retire held actions',
    (t) async {
      final a = _Gateway(), b = _Gateway();
      final old = await _make(a), next = await _make(b);
      final owner = ValueNotifier(old);
      addTearDown(owner.dispose);
      await _mount(t, old, owner: owner);
      await _showBackup(t);
      final oldClick = await _readButton(t, 'store-a');
      final gate = a.pending = Completer();
      oldClick();
      owner.value = next;
      await t.pumpAndSettle();
      gate.complete(
        const GuestBackupArchiveInventory(storage: 'store-a', archives: []),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('No matching archive returned'), findsNothing);
      oldClick();
      expect(a.calls.length, 1);
      expect(b.calls, isEmpty);
      await _showBackup(t);
      final freshClick = await _readButton(t, 'store-a');
      b.node = 'beta';
      await next.refresh();
      await t.pumpAndSettle();
      freshClick();
      expect(b.calls, isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      old.dispose();
      next.dispose();
    },
  );
  testWidgets(
    'an observed invalid clock cannot revive a held follow-up action',
    (t) async {
      final g = _Gateway();
      final c = await _make(g);
      try {
        await _mount(t, c);
        await _showBackup(t);
        final click = await _readButton(t, 'store-a');
        final old = g.now;
        g.now = old.subtract(const Duration(seconds: 1));
        click();
        expect(g.calls, isEmpty);
        g.now = old;
        click();
        expect(g.calls, isEmpty);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets(
    'delayed storage discovery cannot renew a frozen foreground deadline',
    (t) async {
      final g = _Gateway();
      final c = await _make(g);
      try {
        g.storageStarted = Completer();
        g.storageGate = Completer();
        final read = c.refresh();
        await g.storageStarted!.future;
        await t.pump(const Duration(minutes: 2, seconds: 1));
        g.storageGate!.complete();
        await read;
        final scope = c.maintenanceReviewScope('alpha')!;
        expect(c.maintenanceBackupReadTime(scope), isNull);
        expect(g.calls, isEmpty);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets(
    'partial identities and template/duplicate VMIDs cannot yield a follow-up',
    (t) async {
      final g = _Gateway()..reportedId = 'qemu/999';
      final c = await _make(g);
      try {
        await _mount(t, c);
        await _showBackup(t);
        expect(find.byKey(const Key('maintenance-read-store-a')), findsNothing);
        expect(find.textContaining('No current, unambiguous'), findsOneWidget);
        expect(find.byKey(const Key('maintenance-followup-102')), findsNothing);
        g.includeDuplicate = true;
        await c.refresh();
        await t.pumpAndSettle();
        expect(c.maintenanceReviewScope('alpha'), isNull);
        expect(g.calls, isEmpty);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets(
    'paging stores never reads or revives prior actions and conflicting archive paths withhold dates',
    (t) async {
      final g = _Gateway()
        ..storageIds = [for (var i = 0; i < 8; i++) 'store-$i']
        ..mode = 4;
      final c = await _make(g);
      try {
        await _mount(t, c);
        await _showBackup(t);
        final first = await _readButton(t, 'store-0');
        final more = find.text('More storage');
        await t.ensureVisible(more);
        await t.tap(more);
        await t.pumpAndSettle();
        first();
        expect(g.calls, isEmpty);
        expect(find.text('Read archives: store-0'), findsNothing);
        (await _readButton(t, 'store-7'))();
        await t.pumpAndSettle();
        expect(g.calls, ['alpha/qemu/101/store-7']);
        expect(
          find.textContaining('Incomplete archive response'),
          findsOneWidget,
        );
        expect(find.textContaining('2026-12-18 01:00:00 UTC'), findsNothing);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  for (final remove in [false, true]) {
    testWidgets(
      'a covered NodePage launcher ${remove ? 'removal' : 'replacement'} expires old archive evidence',
      (t) async {
        final g = _Gateway(), other = _Gateway();
        final c = await _make(g), next = await _make(other);
        final launcher = ValueNotifier<AppController?>(c);
        final nav = GlobalKey<NavigatorState>();
        late VoidCallback oldLaunch;
        try {
          await _mount(
            t,
            c,
            nav: nav,
            launcher: launcher,
            captureLauncher: (fn) => oldLaunch = fn,
          );
          await _showBackup(t);
          final read = await _readButton(t, 'store-a');
          final gate = g.pending = Completer();
          read();
          await t.pump();
          launcher.value = remove ? null : next;
          await t.pumpAndSettle();
          expect(c.maintenanceReviewScope('alpha'), isNotNull);
          gate.complete(
            const GuestBackupArchiveInventory(storage: 'store-a', archives: []),
          );
          await t.pumpAndSettle();
          expect(
            find.textContaining('No matching archive returned'),
            findsNothing,
          );
          expect(
            find.byKey(const Key('maintenance-read-store-a')),
            findsNothing,
          );
          read();
          nav.currentState!.pop();
          await t.pumpAndSettle();
          oldLaunch();
          await t.pumpAndSettle();
          expect(find.byType(NodeMaintenancePage), findsNothing);
          expect(g.calls.length, 1);
          expect(other.calls, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          launcher.dispose();
          c.dispose();
          next.dispose();
        }
      },
    );
  }
  testWidgets(
    'a known pending guest operation retires the handoff before an archive read',
    (t) async {
      final g = _Gateway();
      final c = await _make(g);
      try {
        await _mount(t, c);
        await _showBackup(t);
        final click = await _readButton(t, 'store-a');
        c.block = true;
        click();
        expect(g.calls, isEmpty);
        c.block = false;
        click();
        expect(g.calls, isEmpty);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets('a transient dialog cover also retires a selected storage read', (
    t,
  ) async {
    final g = _Gateway();
    final c = await _make(g);
    final nav = GlobalKey<NavigatorState>();
    try {
      await _mount(t, c, nav: nav);
      await _showBackup(t);
      final gate = g.pending = Completer();
      final click = await _readButton(t, 'store-a');
      click();
      await t.pump();
      unawaited(
        nav.currentState!.push<void>(
          DialogRoute(
            context: nav.currentContext!,
            builder: (_) => const AlertDialog(title: Text('Covered')),
          ),
        ),
      );
      nav.currentState!.pop();
      gate.complete(
        const GuestBackupArchiveInventory(storage: 'store-a', archives: []),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('No matching archive returned'), findsNothing);
      click();
      expect(g.calls.length, 1);
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    }
  });
}
