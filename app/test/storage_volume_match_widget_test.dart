import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/core/storage_content.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/storage_page.dart';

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

final class _Lock implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      AppLockProof.verified;
  @override
  Future<void> commitPolicy(AppLockAction action) async {}
}

const storage = StoragePool(
  node: 'alpha',
  id: 'library',
  type: 'dir',
  enabled: true,
  active: true,
  contentTypes: ['images', 'rootdir'],
);

final class _Gateway implements PveGateway, StorageContentGateway {
  DateTime now = DateTime.utc(2026, 12, 20, 8, 1);
  late DateTime fetchedAt = now.subtract(const Duration(seconds: 10));
  final calls = <StorageContentKind>[];
  List<String> aliases = [];
  List<StoragePool> neighbors = [];
  bool partial = false, deny = false, malformed = false;
  Completer<StorageContent>? gate;
  @override
  Future<String> version() async => '9.2.0';
  @override
  Future<Inventory> inventory() async => Inventory.fromResources([
    for (final n in ['alpha', 'beta', ...aliases])
      {'type': 'node', 'node': n, 'status': 'online'},
    {'type': 'qemu', 'node': 'alpha', 'vmid': 101, 'name': 'Private guest'},
    {'type': 'qemu', 'node': 'beta', 'vmid': 102},
    {'type': 'qemu', 'node': 'alpha', 'vmid': 103},
    {'type': 'lxc', 'node': 'alpha', 'vmid': 104},
  ], fetchedAt: fetchedAt);
  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection(values: [storage, ...neighbors]);
  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: const []);
  StorageContent content(StorageContentKind kind) => StorageContent.fromRows(
    [
      if (kind == StorageContentKind.vm) ...[
        {'volid': 'library:101/vm-101-disk-0.qcow2', 'vmid': 101},
        {'volid': 'library:vm-102-disk-0', 'vmid': 102},
        {'volid': 'library:vm-103-disk-0', if (malformed) 'vmid': 103.0},
        {'volid': 'library:vm-104-disk-0', 'vmid': 104},
        {'volid': 'library:vm-105-disk-0', 'vmid': 105},
      ] else
        {'volid': 'library:subvol-104-disk-0', 'vmid': 104},
      if (partial) {'volid': 'library:/unreadable'},
    ],
    storage: storage.id,
    kind: kind,
  );
  @override
  Future<StorageContent> storageContent(
    StoragePool pool,
    StorageContentKind kind,
  ) async {
    expect(pool, same(storage));
    calls.add(kind);
    if (deny) throw const PveFailure('not allowed', status: 403);
    if (gate case final pending?) return pending.future;
    return content(kind);
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected ${invocation.memberName}');
}

Future<AppController> _make(_Gateway g) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  if (repo.readProfiles().isEmpty) await repo.save(profile, credentials);
  final c = AppController(
    repository: repo,
    gatewayFactory: (_, _) => g,
    inventoryClock: () => g.now,
  );
  await c.initialize();
  return c;
}

Future<TabController> mount(
  WidgetTester t,
  AppController c, {
  GlobalKey<NavigatorState>? nav,
  AppLockController? lock,
  bool large = false,
  ValueNotifier<bool>? owner,
}) async {
  if (large) {
    t.view.physicalSize = const Size(320, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }
  Widget page() => StoragePage(
    controller: c,
    storage: storage,
    profileId: c.active!.id,
    generation: c.connectionGeneration,
  );
  await t.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      builder: (context, child) {
        final content = MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
          child: child!,
        );
        return lock == null
            ? content
            : AppLockScope(lock: lock, child: content);
      },
      home: owner == null
          ? page()
          : ValueListenableBuilder(
              valueListenable: owner,
              builder: (_, live, _) => live ? page() : const Scaffold(),
            ),
    ),
  );
  await t.pumpAndSettle();
  final button = find.byKey(const Key('open-storage-volumes'));
  await t.scrollUntilVisible(
    button.hitTestable(),
    120,
    scrollable: find.descendant(
      of: find.byKey(const Key('storage-overview-list')),
      matching: find.byType(Scrollable),
    ),
  );
  final tabs = DefaultTabController.of(t.element(button));
  await t.tap(button);
  await t.pumpAndSettle();
  return tabs;
}

final review = find.byKey(const Key('match-reported-volume-guest-ids'));
final heading = find.text('Reported guest ID matches');
Future<void> choose(WidgetTester t, String text) async {
  final target = find.widgetWithText(ChoiceChip, text);
  await t.ensureVisible(target);
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t) async {
  await t.scrollUntilVisible(
    review.hitTestable(),
    90,
    scrollable: find.descendant(
      of: find.byKey(const Key('storage-content-list')),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    ),
  );
  await t.tap(review);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'annotate loaded volume rows using only explicitly reported ID and exact same inventory kind',
    (t) async {
      final g = _Gateway()
        ..neighbors = const [
          StoragePool(node: 'beta', id: 'library', type: 'dir'),
        ];
      final c = await _make(g);
      try {
        await mount(t, c, large: true);
        expect(g.calls, isEmpty);
        await choose(t, 'VM volumes');
        expect(review, findsOneWidget);
        await open(t);
        expect(heading, findsOneWidget);
        expect(find.textContaining('2026-12-20 08:01:00 UTC'), findsOneWidget);
        expect(find.textContaining('2026-12-20 08:00:50 UTC'), findsOneWidget);
        expect(find.textContaining('Private guest'), findsNothing);
        final list = find.byKey(const Key('volume-id-match-list'));
        for (final text in [
          'Inventory: VM 101 on alpha',
          'Inventory: VM 102 on beta',
          'No usable reported guest ID for this volume.',
          'The same ID is listed as a different guest kind.',
          'VM 105 not found in loaded guest inventory.',
        ]) {
          final target = find.text(text);
          await t.scrollUntilVisible(
            target,
            100,
            scrollable: find.descendant(
              of: list,
              matching: find.byType(Scrollable),
            ),
          );
          expect(target, findsOneWidget);
        }
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(heading, findsNothing);
        expect(review, findsOneWidget);
        expect(g.calls, [StorageContentKind.vm]);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  for (final ev in [
    'cover',
    'tab',
    'owner',
    'refresh',
    'background',
    'lock',
    'expiry',
    'clock',
    'denied',
    'partial',
    'alias',
    'malformed',
    'storage-alias',
  ]) {
    testWidgets('review cannot adopt returned volume evidence after $ev', (
      t,
    ) async {
      final g = _Gateway();
      if (ev == 'alias') g.aliases = ['ALPHA'];
      if (ev == 'storage-alias') {
        g.neighbors = const [
          StoragePool(node: 'alpha', id: 'libra\u200bry', type: 'dir'),
        ];
      }
      if (ev == 'expiry') {
        g.fetchedAt = g.now.subtract(const Duration(seconds: 95));
      }
      final c = await _make(g);
      final nav = GlobalKey<NavigatorState>(), owner = ValueNotifier(true);
      final lock = AppLockController(_Lock());
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      try {
        final tabs = await mount(t, c, nav: nav, lock: lock, owner: owner);
        final gate = g.gate = Completer<StorageContent>();
        await t.tap(find.widgetWithText(ChoiceChip, 'VM volumes'));
        await t.pump();
        expect(g.calls, [StorageContentKind.vm]);
        switch (ev) {
          case 'cover':
            unawaited(
              nav.currentState!.push<void>(
                MaterialPageRoute(builder: (_) => const Scaffold()),
              ),
            );
            nav.currentState!.pop();
          case 'tab':
            tabs.index = 1;
            tabs.index = 0;
          case 'owner':
            owner.value = false;
            await t.pump();
          case 'refresh':
            await c.refresh();
          case 'background':
            c.setForeground(false);
            c.setForeground(true);
          case 'lock':
            lock.profileChanged();
            await lock.authenticate(AppLockAction.open);
          case 'expiry':
            await t.pump(const Duration(seconds: 30));
          case 'clock':
            g.now = g.now.subtract(const Duration(seconds: 1));
          case 'denied':
            gate.completeError(const PveFailure('private', status: 403));
          case 'partial':
            g.partial = true;
          case 'malformed':
            g.malformed = true;
        }
        if (!gate.isCompleted) gate.complete(g.content(StorageContentKind.vm));
        await t.pumpAndSettle();
        expect(review, findsNothing);
        expect(heading, findsNothing);
        expect(g.calls, [StorageContentKind.vm]);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        lock.dispose();
        owner.dispose();
        c.dispose();
      }
    });
  }
  testWidgets(
    'cover retires displayed comparison and held callback; explicit reload re-arms',
    (t) async {
      final g = _Gateway(),
          c = await _make(g),
          nav = GlobalKey<NavigatorState>();
      try {
        await mount(t, c, nav: nav);
        await choose(t, 'VM volumes');
        final first = t.widget<OutlinedButton>(review).onPressed!;
        await open(t);
        unawaited(
          nav.currentState!.push<void>(
            MaterialPageRoute(builder: (_) => const Scaffold()),
          ),
        );
        nav.currentState!.pop();
        await t.pumpAndSettle();
        first();
        await t.pumpAndSettle();
        expect(heading, findsNothing);
        expect(review, findsNothing);
        await t.tap(find.byTooltip('Reload guest volumes'));
        await t.pumpAndSettle();
        first();
        await t.pumpAndSettle();
        expect(heading, findsNothing);
        await open(t);
        expect(heading, findsOneWidget);
        expect(g.calls, [StorageContentKind.vm, StorageContentKind.vm]);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  testWidgets(
    'late VM rows cannot replace a manually selected container report',
    (t) async {
      final g = _Gateway(), c = await _make(g);
      try {
        await mount(t, c);
        final gate = g.gate = Completer<StorageContent>();
        await t.tap(find.widgetWithText(ChoiceChip, 'VM volumes'));
        await t.pump();
        g.gate = null;
        await choose(t, 'Container volumes');
        gate.complete(g.content(StorageContentKind.vm));
        await t.pumpAndSettle();
        await open(t);
        expect(find.text('Inventory: Container 104 on alpha'), findsOneWidget);
        expect(find.text('Inventory: VM 101 on alpha'), findsNothing);
        expect(g.calls, [StorageContentKind.vm, StorageContentKind.container]);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
  testWidgets(
    'a displayed report expires at the original inventory deadline even on a frozen clock',
    (t) async {
      final g = _Gateway();
      g.fetchedAt = g.now.subtract(const Duration(seconds: 90));
      final c = await _make(g);
      try {
        await mount(t, c);
        await choose(t, 'VM volumes');
        await open(t);
        expect(heading, findsOneWidget);
        await t.pump(const Duration(seconds: 31));
        await t.pumpAndSettle();
        expect(heading, findsNothing);
        expect(review, findsNothing);
        expect(g.calls, [StorageContentKind.vm]);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );
}
