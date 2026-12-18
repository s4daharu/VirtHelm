import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_inventory.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/cached_resource_details.dart';
import 'package:virthelm/ui/node_browser_page.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/storage_browser_page.dart';
import 'package:virthelm/ui/storage_page.dart';
import 'package:virthelm/ui/theme.dart';

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _ReadCountingInventoryController extends AppController {
  _ReadCountingInventoryController(ProfileRepository repository)
    : super(repository: repository);

  int refreshes = 0;

  @override
  Future<void> refresh() async {
    refreshes++;
  }
}

class _PowerAuthorizedInventoryController extends AppController {
  _PowerAuthorizedInventoryController({
    required super.repository,
    required super.inventoryClock,
  });

  final _configuration = Object();

  @override
  ForegroundReadSession? get taskInspectionSession => active == null
      ? null
      : (
          connection: (
            profileId: active!.id,
            generation: connectionGeneration,
            networkEpoch: 0,
            authEpoch: 0,
            configuration: _configuration,
          ),
          foregroundEpoch: 0,
        );
}

const _guest = Guest(
  node: 'lab-node',
  vmid: 101,
  kind: 'qemu',
  name: 'Sample guest',
  status: 'running',
);
const _node = Node(name: 'lab-node', status: 'online', cpu: 0.2);
const _storage = StoragePool(
  node: 'lab-node',
  id: 'sample-storage',
  type: 'dir',
  active: true,
  enabled: true,
);

Future<AppController> _controller(
  DateTime Function() now, {
  bool powerAuthorized = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final repository = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  final controller =
      (powerAuthorized
            ? _PowerAuthorizedInventoryController(
                repository: repository,
                inventoryClock: now,
              )
            : AppController(repository: repository, inventoryClock: now))
        ..active = const ConnectionProfile(
          id: 'lab',
          name: 'A long connection name',
          endpoint: 'https://lab.example',
          allowInvalidCertificates: true,
          lastServerVersion: '9.2.0',
        )
        ..inventory = Inventory(
          nodes: const [_node],
          guests: const [_guest],
          fetchedAt: now(),
        )
        ..storages = const [_storage];
  addTearDown(controller.dispose);
  return controller;
}

void main() {
  testWidgets(
    'Storage filters are reachable in the first ordinary phone viewport',
    (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = await _controller(DateTime.now);
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.light),
          home: StorageBrowserPage(
            controller: controller,
            profileId: 'lab',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      for (final key in [
        'storage-browser-search',
        'storage-content-filter',
        'storage-refine-filters',
      ]) {
        expect(find.byKey(Key(key)).hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Watch Brief storage ledger in ${brightness.name} at 320dp/200%',
      (tester) async {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = await _controller(DateTime.now);
        await tester.pumpWidget(
          MaterialApp(
            theme: virthelmTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: StorageBrowserPage(
              controller: controller,
              profileId: 'lab',
              generation: controller.connectionGeneration,
            ),
          ),
        );
        expect(find.text('STORAGE / READ ONLY'), findsOneWidget);
        expect(find.text('Storage by node'), findsOneWidget);
        final list = find
            .descendant(
              of: find.byKey(const Key('storage-browser-list')),
              matching: find.byType(Scrollable),
            )
            .first;
        final row = find.widgetWithText(StorageInventoryTile, _storage.id);
        await tester.scrollUntilVisible(row, 160, scrollable: list);
        expect(
          find.descendant(of: row, matching: find.byType(Card)),
          findsNothing,
        );
        final identity = find.text(_storage.id);
        await tester.scrollUntilVisible(
          identity.hitTestable(),
          120,
          scrollable: list,
        );
        await tester.pumpAndSettle();
        await tester.tap(identity);
        await tester.pumpAndSettle();
        expect(find.text('STORAGE / OBSERVATION'), findsOneWidget);
        expect(find.text('Capacity snapshot'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(StorageBrowserPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final kind in ['node', 'storage']) {
    testWidgets('$kind section menu works at 320dp and 200% text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller(DateTime.now);
      final generation = controller.connectionGeneration;
      const storage = StoragePool(
        node: 'lab-node',
        id: 'sample-storage',
        type: 'dir',
        active: true,
        enabled: true,
        used: 600 * 1024 * 1024,
        total: 1024 * 1024 * 1024,
        available: 389 * 1024 * 1024,
      );
      controller.storages = const [storage];
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark, highContrast: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: kind == 'node'
              ? NodePage(
                  controller: controller,
                  node: _node,
                  profileId: 'lab',
                  generation: generation,
                )
              : StoragePage(
                  controller: controller,
                  storage: storage,
                  profileId: 'lab',
                  generation: generation,
                ),
        ),
      );
      await tester.pumpAndSettle();
      final menu = find.byKey(ValueKey('$kind-section-menu'));
      expect(menu.hitTestable(), findsOneWidget);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final overview = find.byKey(ValueKey('$kind-section-0'));
      final history = find.byKey(ValueKey('$kind-section-1'));
      expect(
        tester.widget<CheckedPopupMenuItem<int>>(overview).checked,
        isTrue,
      );
      await tester.tap(history);
      await tester.pumpAndSettle();
      final listKey = Key(
        kind == 'node' ? 'node-metrics-list' : 'storage-capacity-list',
      );
      expect(find.byKey(listKey).hitTestable(), findsOneWidget);
      if (kind == 'node') {
        expect(find.textContaining('Node: lab-node'), findsOneWidget);
      }
      final scrollable = find.descendant(
        of: find.byKey(listKey),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Load history'),
        110,
        scrollable: scrollable,
      );
      expect(find.text('Load history'), findsOneWidget);
      if (kind == 'storage') {
        final amount = find.byKey(const Key('storage-history-available'));
        await tester.scrollUntilVisible(amount, 120, scrollable: scrollable);
        expect(find.text('Available: 389.0 MiB'), findsOneWidget);
        expect(find.text('Capacity snapshot'), findsOneWidget);
        controller.storageMessage = 'Could not refresh storage.';
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text('Last observed capacity'), findsOneWidget);
        expect(find.text('Capacity snapshot'), findsNothing);
        controller.storages = const [];
      } else {
        controller.inventory = Inventory.fromResources([]);
      }
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Load history'), findsNothing);
      expect(find.textContaining('is unavailable because'), findsOneWidget);
      expect(find.byKey(const Key('storage-history-snapshot')), findsNothing);
      expect(menu.hitTestable(), findsOneWidget);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckedPopupMenuItem<int>>(history).checked, isTrue);
      await tester.tap(overview);
      await tester.pumpAndSettle();
      expect(
        find.byKey(Key('$kind-overview-list')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Home shows the infrastructure summary before capacity caveats', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _controller(DateTime.now);
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('home-observation-summary')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Infrastructure').hitTestable(), findsOneWidget);
    final scroll = find
        .descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        )
        .first;
    final node = find.text('lab-node');
    await tester.scrollUntilVisible(node, 100, scrollable: scroll);
    expect(node.hitTestable(), findsOneWidget);
    final capacity = find.byKey(const Key('capacity-review'));
    await tester.scrollUntilVisible(capacity, 140, scrollable: scroll);
    expect(
      tester.getTopLeft(find.text('Storage')).dy,
      lessThan(tester.getTopLeft(capacity).dy),
    );
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 412.0]) {
    testWidgets('Storage keeps capacity readable at ${width}dp', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller(DateTime.now);
      const storage = StoragePool(
        node: 'lab-node',
        id: 'a-long-storage-pool-name',
        type: 'dir',
        active: true,
        enabled: true,
        used: 8 * 1024 * 1024 * 1024,
        total: 16 * 1024 * 1024 * 1024,
        contentTypes: [
          'images',
          'rootdir',
          'vztmpl',
          'backup',
          'iso',
          'snippets',
        ],
      );
      controller.storages = const [storage];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ShellPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      final list = find.byKey(const Key('home-overview-list'));
      final scroll = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      final row = find.widgetWithText(Card, storage.id);
      await tester.scrollUntilVisible(row, 230, scrollable: scroll);
      final capacity = find.descendant(
        of: row,
        matching: find.byKey(const Key('storage-row-capacity')),
      );
      await Scrollable.ensureVisible(tester.element(capacity), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(capacity.hitTestable(), findsOneWidget);
      expect(tester.widget<Text>(capacity).data, '8.0 GiB / 16.0 GiB used');
      expect(
        find.descendant(of: row, matching: find.text('50.0%')),
        findsOneWidget,
      );
      const types = 'images, rootdir, vztmpl, backup, iso, snippets';
      expect(find.text(types), findsNothing);
      await tester.tap(capacity);
      await tester.pumpAndSettle();
      final detail = find.byKey(const Key('storage-content-types'));
      await tester.ensureVisible(detail);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(detail).data, types);
      expect(tester.widget<Text>(detail).maxLines, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Storage browser searches beyond the bounded Home preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _controller(DateTime.now);
    controller.storages = [
      for (var index = 0; index < 40; index++)
        StoragePool(
          id: 'pool-$index',
          node: 'lab-node',
          type: 'dir',
          active: true,
          contentTypes: index == 38 ? const ['backup'] : const ['iso'],
          used: 32,
          total: 128,
        ),
    ];
    controller.storageMessage = 'Storage could not be read from one node.';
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
    final home = find
        .descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        )
        .first;
    final browse = find.byKey(const Key('browse-storage'));
    await tester.scrollUntilVisible(browse, 220, scrollable: home);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Showing 3 of 40 visible entries'),
      findsOneWidget,
    );
    expect(find.text('pool-38'), findsNothing);
    await tester.tap(browse);
    await tester.pumpAndSettle();
    expect(find.text('Storage data is incomplete'), findsOneWidget);
    expect(
      find.text('Storage could not be read from one node.'),
      findsOneWidget,
    );
    final search = find.byKey(const Key('storage-browser-search'));
    final list = find.byKey(const Key('storage-browser-list'));
    final scroll = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(search, 180, scrollable: scroll);
    await tester.enterText(search, 'BACKUP');
    await tester.pumpAndSettle();
    expect(find.text('1 OF 40 VISIBLE'), findsOneWidget);
    final row = find.widgetWithText(StorageInventoryTile, 'pool-38');
    await tester.scrollUntilVisible(row, 150, scrollable: scroll);
    final status = find.descendant(of: row, matching: find.byType(StatusChip));
    expect(tester.widget<StatusChip>(status).lastObserved, isTrue);
    expect(find.text('pool-39'), findsNothing);
    await tester.scrollUntilVisible(search, -180, scrollable: scroll);
    await tester.enterText(search, 'does-not-exist');
    await tester.pumpAndSettle();
    final noMatches = find.text('No matching entries');
    await tester.scrollUntilVisible(noMatches, 180, scrollable: scroll);
    expect(noMatches, findsOneWidget);
    final clear = find.text('Clear search');
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.text('40 OF 40 VISIBLE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'storage content facet is exact, combines with search and keeps per-node rows',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final controller =
          _ReadCountingInventoryController(
              ProfileRepository(
                await SharedPreferences.getInstance(),
                _Vault(),
              ),
            )
            ..active = const ConnectionProfile(
              id: 'lab',
              name: 'Fixture',
              endpoint: 'https://fixture.invalid',
            );
      addTearDown(controller.dispose);
      controller.inventory = Inventory(
        nodes: const [_node],
        guests: const [],
        fetchedAt: DateTime.now(),
      );
      const east = StoragePool(
        node: 'east',
        id: 'shared',
        type: 'nfs',
        contentTypes: ['backup'],
      );
      const west = StoragePool(
        node: 'west',
        id: 'shared',
        type: 'nfs',
        contentTypes: ['backup', 'images'],
      );
      const nameOnly = StoragePool(
        node: 'west',
        id: 'backup-in-name',
        type: 'dir',
        contentTypes: ['images'],
      );
      const unknown = StoragePool(
        node: 'west',
        id: 'empty-report',
        type: 'dir',
      );
      const different = StoragePool(
        node: 'east',
        id: 'old',
        type: 'dir',
        contentTypes: ['backup-other'],
      );
      controller.storages = const [east, west, nameOnly, unknown, different];
      controller.storageMessage = 'Storage could not be read from one node.';
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark, highContrast: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ShellPage(controller: controller),
        ),
      );
      final home = find
          .descendant(
            of: find.byKey(const Key('home-overview-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      final browse = find.byKey(const Key('browse-storage'));
      await tester.scrollUntilVisible(browse, 180, scrollable: home);
      await tester.pumpAndSettle();
      await tester.ensureVisible(browse);
      await tester.pumpAndSettle();
      expect(browse.hitTestable(), findsOneWidget);
      await tester.tap(browse);
      await tester.pumpAndSettle();
      expect(find.byType(StorageBrowserPage), findsOneWidget);

      final dropdown = find.byKey(const Key('storage-content-filter'));
      expect(dropdown, findsOneWidget);
      final search = find.byKey(const Key('storage-browser-search'));
      final scroll = find
          .descendant(
            of: find.byKey(const Key('storage-browser-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      final collision = find.widgetWithText(
        StorageInventoryTile,
        'backup-in-name',
      );
      await tester.scrollUntilVisible(collision, 140, scrollable: scroll);
      final oldTap = tester.widget<StorageInventoryTile>(collision).onTap!;
      Future<void> choose(String label) async {
        await tester.ensureVisible(dropdown);
        await tester.pumpAndSettle();
        expect(tester.getSize(dropdown).height, greaterThanOrEqualTo(48));
        await tester.tap(dropdown);
        await tester.pumpAndSettle();
        final option = find.text(label).last;
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      await choose('Backup archives');
      expect(find.text('2 OF 5 VISIBLE'), findsOneWidget);
      oldTap();
      await tester.pumpAndSettle();
      expect(find.byType(StoragePage), findsNothing);
      expect(collision, findsNothing);
      expect(find.text('Storage data is incomplete'), findsOneWidget);
      final eastTile = find.byWidgetPredicate(
        (widget) =>
            widget is StorageInventoryTile && identical(widget.storage, east),
      );
      await tester.scrollUntilVisible(eastTile, 140, scrollable: scroll);
      final oldEastTap = tester.widget<StorageInventoryTile>(eastTile).onTap!;

      await tester.ensureVisible(search);
      await tester.enterText(search, ' WEST ');
      await tester.pumpAndSettle();
      expect(find.text('1 OF 5 VISIBLE'), findsOneWidget);
      oldEastTap();
      await tester.pumpAndSettle();
      expect(find.byType(StoragePage), findsNothing);
      final result = find.widgetWithText(StorageInventoryTile, 'shared');
      await tester.scrollUntilVisible(result, 140, scrollable: scroll);
      expect(tester.widget<StorageInventoryTile>(result).storage, same(west));
      await tester.ensureVisible(result);
      await tester.pumpAndSettle();
      expect(result.hitTestable(), findsOneWidget);
      final coveredTap = tester.widget<StorageInventoryTile>(result).onTap!;
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(
        tester.widget<StoragePage>(find.byType(StoragePage)).storage,
        same(west),
      );
      coveredTap();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(StorageBrowserPage), findsOneWidget);

      await choose('Container templates');
      expect(find.text('0 OF 5 VISIBLE'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('No matching entries'),
        120,
        scrollable: scroll,
      );
      expect(find.text('No matching entries'), findsOneWidget);
      await choose('All storage');
      expect(find.text('3 OF 5 VISIBLE'), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, ' WEST ');
      expect(controller.refreshes, 0);
      controller.active = const ConnectionProfile(
        id: 'other',
        name: 'Other fixture',
        endpoint: 'https://other.invalid',
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(dropdown, findsNothing);
      expect(search, findsNothing);
      expect(find.text('Storage view expired'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Storage refines by exact node and reported state with independent clearing',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const profile = ConnectionProfile(
        id: 'lab',
        name: 'Fixture',
        endpoint: 'https://fixture.invalid',
      );
      final controller = _ReadCountingInventoryController(
        ProfileRepository(prefs, _Vault()),
      )..active = profile;
      addTearDown(controller.dispose);
      const active = StoragePool(
        node: 'pve1',
        id: 'shared',
        type: 'nfs',
        active: true,
        contentTypes: ['backup'],
      );
      const otherNode = StoragePool(
        node: 'pve10',
        id: 'shared',
        type: 'nfs',
        active: true,
        contentTypes: ['backup'],
      );
      const disabled = StoragePool(
        node: 'pve1',
        id: 'shared-old',
        type: 'dir',
        active: true,
        enabled: false,
        contentTypes: ['backup'],
      );
      const unknown = StoragePool(
        node: 'pve1',
        id: 'shared-unknown',
        type: 'dir',
        contentTypes: ['backup'],
      );
      const nonBackup = StoragePool(
        node: 'pve1',
        id: 'shared-iso',
        type: 'dir',
        active: true,
        contentTypes: ['iso'],
      );
      controller.storages = const [
        active,
        otherNode,
        disabled,
        unknown,
        nonBackup,
      ];
      controller.storageMessage = 'Storage could not be read from one node.';

      Future<void> mount(String profileId) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: virthelmTheme(Brightness.dark, highContrast: true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: StorageBrowserPage(
              controller: controller,
              profileId: profileId,
              generation: controller.connectionGeneration,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount('lab');
      final scroll = find
          .descendant(
            of: find.byKey(const Key('storage-browser-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      final node = find.byKey(const Key('storage-node-filter'));
      final status = find.byKey(const Key('storage-status-filter'));
      final content = find.byKey(const Key('storage-content-filter'));
      final search = find.byKey(const Key('storage-browser-search'));
      final refine = find.byKey(const Key('storage-refine-filters'));

      Future<void> tap(Finder finder) async {
        expect(finder, findsOneWidget);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        expect(finder.hitTestable(), findsOneWidget);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> choose(Finder dropdown, String label) async {
        expect(dropdown, findsOneWidget);
        final bounds = tester.getRect(dropdown);
        expect(bounds.height, greaterThanOrEqualTo(48));
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(320));
        await tap(dropdown);
        await tap(find.text(label).last);
      }

      Future<void> expectCount(int visible, int total) async {
        final count = find.text('$visible OF $total VISIBLE');
        await tester.ensureVisible(count);
        await tester.pumpAndSettle();
        expect(count.hitTestable(), findsOneWidget);
      }

      await tap(refine);
      await choose(node, 'pve1');
      final nodeMenu = tester.widget<DropdownButton<({String? node})>>(node);
      final staleNodeChanged = nodeMenu.onChanged!;
      final pve10Value = nodeMenu.items!
          .firstWhere((item) => (item.child as Text).data == 'pve10')
          .value;
      await choose(status, 'Active');
      await choose(content, 'Backup archives');
      await tester.ensureVisible(search);
      await tester.enterText(search, ' SHARED ');
      await tester.pumpAndSettle();
      await expectCount(1, 5);
      final match = find.widgetWithText(StorageInventoryTile, 'shared');
      await tester.scrollUntilVisible(match, 150, scrollable: scroll);
      expect(tester.widget<StorageInventoryTile>(match).storage, same(active));
      final staleRowTap = tester.widget<StorageInventoryTile>(match).onTap!;

      await choose(status, 'Disabled');
      staleNodeChanged(pve10Value);
      staleRowTap();
      await tester.pumpAndSettle();
      expect(find.byType(StoragePage), findsNothing);
      await expectCount(1, 5);
      await tester.scrollUntilVisible(
        find.text(disabled.id),
        150,
        scrollable: scroll,
      );
      await choose(status, 'Unknown');
      await expectCount(1, 5);
      await tester.scrollUntilVisible(
        find.text(unknown.id),
        150,
        scrollable: scroll,
      );
      await choose(status, 'Active');
      staleRowTap();
      await tester.pumpAndSettle();
      expect(find.byType(StoragePage), findsNothing);

      await choose(node, 'All nodes');
      await expectCount(2, 5);
      // A queued menu selection cannot choose a node that just disappeared.
      final pendingNodeChange = tester
          .widget<DropdownButton<({String? node})>>(node)
          .onChanged!;
      final fullSnapshot = controller.storages;
      controller.storages = const [active, disabled, unknown, nonBackup];
      controller.notifyListeners();
      pendingNodeChange(pve10Value);
      await tester.pumpAndSettle();
      await expectCount(1, 4);
      controller.storages = fullSnapshot;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      await expectCount(2, 5);
      await choose(node, 'pve10');
      await expectCount(1, 5);
      // Losing the selected row never silently broadens the search.
      controller.storages = const [active, disabled, unknown, nonBackup];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      await expectCount(0, 4);
      await tester.scrollUntilVisible(
        find.text('No matching entries'),
        130,
        scrollable: scroll,
      );
      expect(find.text('Storage data is incomplete'), findsOneWidget);

      await choose(node, 'All nodes');
      await expectCount(1, 4);
      await choose(status, 'Any status');
      await expectCount(3, 4);
      expect(tester.widget<TextField>(search).controller!.text, ' SHARED ');
      expect(controller.refreshes, 0);
      expect(prefs.getKeys(), isEmpty);

      await choose(node, 'pve1');
      controller.active = const ConnectionProfile(
        id: 'other',
        name: 'Other fixture',
        endpoint: 'https://other.invalid',
      );
      controller.storages = const [otherNode];
      controller.notifyListeners();
      staleNodeChanged(pve10Value);
      await tester.pumpAndSettle();
      expect(find.text('Storage view expired'), findsOneWidget);
      expect(node, findsNothing);
      expect(search, findsNothing);
      await mount('other');
      await expectCount(1, 1);
      await tap(refine);
      expect(find.text('pve1'), findsNothing);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Storage browser opens the exact node and redacts an expired view',
    (tester) async {
      var now = DateTime.now();
      final controller = await _controller(() => now);
      controller.storages = const [
        StoragePool(node: 'node-a', id: 'shared', type: 'nfs', shared: true),
        StoragePool(node: 'node-b', id: 'shared', type: 'nfs', shared: true),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: StorageBrowserPage(
            controller: controller,
            profileId: 'lab',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      expect(find.byKey(const Key('storage-browser-evidence')), findsNothing);
      now = now.add(const Duration(minutes: 2));
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Last observed storage'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('storage-browser-search')),
        'node-b',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 OF 2 VISIBLE'), findsOneWidget);
      final row = find.widgetWithText(StorageInventoryTile, 'shared');
      final list = find
          .descendant(
            of: find.byKey(const Key('storage-browser-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(row.hitTestable(), 120, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        tester.widget<StoragePage>(find.byType(StoragePage)).storage.node,
        'node-b',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      controller.active = const ConnectionProfile(
        id: 'other',
        name: 'Other lab',
        endpoint: 'https://other.example',
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Storage view expired'), findsOneWidget);
      expect(find.textContaining('node-b'), findsNothing);
      expect(find.byKey(const Key('storage-browser-search')), findsNothing);
    },
  );

  testWidgets('node favorites reorder Home without hiding unhealthy nodes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _controller(DateTime.now);
    await controller.repository.save(
      controller.active!,
      const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
    );
    const name = 'lab-node-with-a-long-name-19';
    controller.inventory = Inventory(
      nodes: const [
        Node(name: 'one', status: 'online'),
        Node(name: 'two', status: 'online'),
        Node(name: 'three', status: 'online'),
        Node(name: name, status: 'online'),
        Node(name: 'down', status: 'offline'),
      ],
      guests: const [],
      fetchedAt: DateTime.now(),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    final home = find
        .descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        )
        .first;
    final browse = find.byKey(const Key('browse-nodes'));
    await tester.scrollUntilVisible(browse, 170, scrollable: home);
    await tester.pumpAndSettle();
    expect(find.text(name), findsNothing);
    await tester.tap(browse);
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('node-browser-search'));
    await tester.enterText(search, 'name-19');
    await tester.pumpAndSettle();
    final star = find.byTooltip('Add $name to node favorites');
    expect(star, findsOneWidget);
    await tester.ensureVisible(star);
    await tester.pumpAndSettle();
    expect(tester.getSize(star).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(find.byType(NodePage), findsNothing);
    expect(find.text('1 OF 5 VISIBLE'), findsOneWidget);
    final remove = find.byTooltip('Remove $name from node favorites');
    expect(remove, findsOneWidget);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(find.text('5 OF 5 VISIBLE'), findsOneWidget);
    // The next lazy row can be outside the viewport at 200% text.
    expect(
      tester
          .widget<NodeInventoryTile>(find.byType(NodeInventoryTile).first)
          .name,
      name,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(remove, 150, scrollable: home);
    expect(
      tester.getTopLeft(find.text('down')).dy,
      lessThan(tester.getTopLeft(find.text(name)).dy),
    );
    expect(find.text('two'), findsNothing);
    await Scrollable.ensureVisible(tester.element(remove), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(remove.hitTestable(), findsOneWidget);
    expect(controller.favoriteNodes, {name});
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(controller.favoriteNodes, isEmpty);
    expect(find.text(name), findsNothing);
    expect(find.byType(NodePage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('duplicate and malformed node rows cannot be starred', (
    tester,
  ) async {
    final controller = await _controller(DateTime.now);
    controller.inventory = Inventory(
      nodes: const [
        _node,
        _node,
        Node(name: 'Unknown', status: 'online'),
      ],
      guests: const [],
      fetchedAt: DateTime.now(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NodeBrowserPage(
          controller: controller,
          profileId: 'lab',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    expect(find.text('lab-node'), findsNWidgets(2));
    expect(find.text('Unknown'), findsOneWidget);
    expect(find.byTooltip('Add lab-node to node favorites'), findsNothing);
    expect(find.byTooltip('Add Unknown to node favorites'), findsNothing);
  });

  testWidgets('Browse nodes reflows at 320dp and opens the exact result', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _controller(DateTime.now);
    controller.inventory = Inventory(
      nodes: [
        for (var i = 0; i < 20; i++)
          Node(
            name: 'lab-node-with-a-long-name-$i',
            status: i == 19 ? 'offline' : 'online',
            cpu: 0.12,
          ),
      ],
      guests: const [],
      fetchedAt: DateTime.now(),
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
    final home = find
        .descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        )
        .first;
    final browse = find.byKey(const Key('browse-nodes'));
    await tester.scrollUntilVisible(browse, 190, scrollable: home);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Showing 3 of 20 visible nodes'),
      findsOneWidget,
    );
    expect(find.text('lab-node-with-a-long-name-19'), findsOneWidget);
    expect(find.text('lab-node-with-a-long-name-10'), findsNothing);
    await tester.tap(browse);
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('node-browser-search'));
    await tester.enterText(search, 'OFFLINE');
    await tester.pumpAndSettle();
    expect(find.text('1 OF 20 VISIBLE'), findsOneWidget);
    final targeted = find.widgetWithText(
      NodeInventoryTile,
      'lab-node-with-a-long-name-19',
    );
    await tester.ensureVisible(targeted);
    await tester.pumpAndSettle();
    await tester.tap(targeted);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NodePage>(find.byType(NodePage)).node.name,
      'lab-node-with-a-long-name-19',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cached node browser is read-only and redacts on profile change',
    (tester) async {
      final now = DateTime.now();
      final controller = await _controller(() => now);
      controller.inventory = null;
      controller.offlineInventoryEnabled = true;
      controller.cachedInventory = OfflineInventorySnapshot(
        fetchedAt: now,
        nodes: const [
          OfflineInventoryNode(name: 'cached-lab-alpha', status: 'online'),
          OfflineInventoryNode(name: 'cached-lab-beta', status: 'offline'),
        ],
        guests: const [],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: NodeBrowserPage(
            controller: controller,
            profileId: 'lab',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      expect(find.text('Cached node list'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('node-browser-search')),
        'BETA',
      );
      await tester.pumpAndSettle();
      final cached = find.widgetWithText(NodeInventoryTile, 'cached-lab-beta');
      final widget = tester.widget<NodeInventoryTile>(cached);
      expect(widget.onTap, isNotNull);
      expect(widget.metrics, isNull);
      expect(
        find.byTooltip('Add cached-lab-beta to node favorites'),
        findsNothing,
      );
      expect(widget.lastObserved, isTrue);
      expect(find.text('1 OF 2 VISIBLE'), findsOneWidget);
      await tester.ensureVisible(cached);
      await tester.pumpAndSettle();
      await tester.tap(cached);
      await tester.pumpAndSettle();
      expect(find.byType(NodePage), findsNothing);
      expect(find.byType(CachedResourceDetails), findsOneWidget);
      expect(find.text('Guests in this saved snapshot'), findsOneWidget);
      expect(find.textContaining('VMs: 0'), findsOneWidget);
      expect(find.byTooltip('Refresh'), findsNothing);
      controller.active = const ConnectionProfile(
        id: 'other',
        name: 'Different lab',
        endpoint: 'https://other.example',
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Cached details unavailable'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Nodes view expired'), findsOneWidget);
      expect(find.textContaining('cached-lab-'), findsNothing);
      expect(find.byKey(const Key('node-browser-search')), findsNothing);
    },
  );

  testWidgets('Home previews favorite workloads without mixing in templates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _controller(DateTime.now);
    const favorite = Guest(
      node: 'lab-node',
      vmid: 104,
      kind: 'qemu',
      name: 'A favorite workload with a long name',
      status: 'running',
    );
    controller.inventory = Inventory(
      nodes: const [_node],
      guests: [
        const Guest(
          node: 'lab-node',
          vmid: 100,
          kind: 'qemu',
          name: 'Only a template',
          status: 'stopped',
          isTemplate: true,
        ),
        for (var i = 101; i <= 103; i++)
          Guest(
            node: 'lab-node',
            vmid: i,
            kind: 'lxc',
            name: 'Container $i',
            status: 'stopped',
          ),
        favorite,
      ],
      fetchedAt: DateTime.now(),
    );
    await controller.repository.save(
      controller.active!,
      const ApiCredentials(
        tokenId: 'test@pve!sample',
        secret: 'fixture-secret',
      ),
    );
    await controller.setGuestFavorite(favorite, true);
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
    final home = find.byKey(const Key('home-overview-list'));
    final scroll = find
        .descendant(of: home, matching: find.byType(Scrollable))
        .first;
    final browse = find.byKey(const Key('browse-home-workloads'));
    await tester.scrollUntilVisible(browse, 220, scrollable: scroll);
    await tester.pumpAndSettle();
    final shown = find.descendant(of: home, matching: find.text(favorite.name));
    await tester.scrollUntilVisible(shown, 150, scrollable: scroll);
    expect(tester.widget<Text>(shown).maxLines, isNull);
    expect(find.text('Showing 3 of 4 visible workloads'), findsOneWidget);
    expect(
      find.descendant(of: home, matching: find.text('Only a template')),
      findsNothing,
    );
    expect(
      find.descendant(of: home, matching: find.text('Container 103')),
      findsNothing,
    );
    await tester.ensureVisible(browse);
    await tester.pumpAndSettle();
    await tester.tap(browse);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Home pairs counts with their source and labels partial inventory',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        final now = DateTime.now();
        final controller = await _controller(() => now);
        final observation = controller.inventory!;
        controller.inventory = null;
        controller.cachedInventory = OfflineInventorySnapshot.fromInventory(
          observation,
        );
        controller.cachedOverview = OfflineOverview(
          fetchedAt: now.subtract(const Duration(hours: 2)),
          totalNodes: 7,
          onlineNodes: 4,
          totalGuests: 99,
          runningGuests: 80,
          stoppedGuests: 19,
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: AnimatedBuilder(
              animation: controller,
              builder: (_, _) => ShellPage(controller: controller),
            ),
          ),
        );
        expect(find.text('CACHED INVENTORY'), findsOneWidget);
        expect(find.text('CACHED COUNTS'), findsNothing);
        final list = find.byKey(const Key('home-overview-list'));
        final scroll = find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          find.bySemanticsLabel('Guests total: 1'),
          160,
          scrollable: scroll,
        );
        expect(find.bySemanticsLabel('Guests total: 99'), findsNothing);
        await tester.scrollUntilVisible(
          find.byKey(const Key('home-observation-summary')),
          -180,
          scrollable: scroll,
        );
        controller.inventory = observation;
        controller.inventoryWarning = 'Some guest records were omitted.';
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text('Partial live inventory'), findsOneWidget);
        expect(find.text('Partial snapshot'), findsOneWidget);
        expect(
          find.textContaining('Some guest records were omitted.'),
          findsOneWidget,
        );
        expect(find.text('CACHED INVENTORY'), findsNothing);
        controller.refreshing = true;
        controller.notifyListeners();
        await tester.pump();
        expect(find.text('Refreshing inventory'), findsWidgets);
        expect(find.textContaining('Previous observation'), findsOneWidget);
        expect(find.text('Live inventory'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('manual-refresh shell relabels inventory when it expires', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var now = DateTime.now();
    final controller = await _controller(() => now);
    const freshness = Key('shell-inventory-freshness');
    Text header() => tester.widget<Text>(find.byKey(freshness));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    controller.setForeground(false);
    controller.setForeground(true);
    await tester.pump();
    expect(header().data, 'Live snapshot');
    expect(find.textContaining('TLS UNVERIFIED'), findsWidgets);
    final homeScroll = find
        .descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Infrastructure'),
      300,
      scrollable: homeScroll,
    );
    expect(find.text('LIVE SNAPSHOT'), findsOneWidget);

    now = now.add(const Duration(minutes: 2));
    await tester.pump(const Duration(minutes: 2));
    expect(header().data, 'Last observed snapshot');
    expect(header().maxLines, isNull);
    expect(find.text('LIVE SNAPSHOT'), findsNothing);
    expect(find.text('LAST OBSERVED'), findsWidgets);
    expect(find.byKey(const Key('device-network-unavailable')), findsNothing);
    await tester.scrollUntilVisible(
      find.text('lab-node'),
      250,
      scrollable: homeScroll,
    );
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(
        find.bySemanticsLabel('Last observed status: online'),
        findsOneWidget,
      );
    } finally {
      semantics.dispose();
    }

    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    await tester.pump();
    expect(header().data, 'No default network');
    expect(find.byKey(const Key('device-network-unavailable')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (width, scale, brightness, highContrast, amoled) in [
    (320.0, 2.0, Brightness.dark, true, true),
    (412.0, 1.0, Brightness.light, false, false),
    (700.0, 1.0, Brightness.dark, false, false),
  ]) {
    testWidgets('workspace reflows at ${width}dp / ${scale}x / $brightness', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller(DateTime.now);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: virthelmTheme(
              brightness,
              highContrast: highContrast,
              amoled: amoled,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: ShellPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();
        final header = find.byKey(const Key('shell-workspace-title'));
        final navigation = find.byType(NavigationBar);
        final trust = find.text('TLS UNVERIFIED');
        expect(tester.widget<Text>(header).data, 'VirtHelm');
        final scroll = find
            .descendant(
              of: find.byKey(const Key('home-overview-list')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Nodes online'),
          120,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Nodes online: 1 / 1'), findsOneWidget);
        expect(trust.hitTestable(), findsOneWidget);

        final titles = scale >= 1.5
            ? const ['Inventory', 'Task log', 'Incidents', 'Settings']
            : const [
                'Guest inventory',
                'Task history',
                'Incident center',
                'App settings',
              ];
        for (var index = 1; index <= titles.length; index++) {
          final bar = tester.getRect(navigation);
          await tester.tapAt(
            Offset(bar.left + bar.width * (index + .5) / 5, bar.top + 24),
          );
          await tester.pumpAndSettle();
          expect(tester.widget<Text>(header).data, titles[index - 1]);
          expect(trust.hitTestable(), findsOneWidget);
          expect(
            find.byTooltip('Switch connection').hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('guest overview keeps observation separate from actions', (
    tester,
  ) async {
    final now = DateTime.now();
    final controller = await _controller(() => now, powerAuthorized: true);
    const primary = Key('guest-primary-action');
    final overview = find.byKey(const Key('guest-overview-list'));
    final status = find.byType(StatusChip);
    final action = find.byKey(primary);
    await tester.pumpWidget(
      MaterialApp(
        theme: virthelmTheme(Brightness.light),
        home: GuestPage(
          controller: controller,
          guest: _guest,
          profileId: 'lab',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    expect(find.text('Live inventory'), findsOneWidget);
    expect(find.text('Live utilization'), findsOneWidget);
    expect(tester.widget<FilledButton>(action).onPressed, isNotNull);

    controller.refreshing = true;
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Refreshing inventory'), findsOneWidget);
    expect(find.textContaining('previous readings'), findsOneWidget);
    expect(find.text('Last observed utilization'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(
        find.bySemanticsLabel('Last observed status: running'),
        findsOneWidget,
      );
    } finally {
      semantics.dispose();
    }
    expect(tester.widget<FilledButton>(action).onPressed, isNull);

    controller.refreshing = false;
    const warning = 'One guest record is incomplete.';
    controller.inventory = Inventory(
      nodes: const [_node],
      guests: const [_guest],
      fetchedAt: now,
      malformedGuestRecords: 1,
    );
    controller.inventoryWarning = warning;
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Partial live inventory'), findsOneWidget);
    expect(find.text('Reported utilization'), findsOneWidget);
    expect(find.text(warning), findsOneWidget);
    expect(tester.widget<FilledButton>(action).onPressed, isNull);

    controller.inventory = Inventory(
      nodes: const [_node],
      guests: const [],
      fetchedAt: now,
      malformedGuestRecords: 1,
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Partial live inventory'), findsOneWidget);
    expect(
      find.textContaining('not visible on its original node'),
      findsOneWidget,
    );
    expect(find.text(warning), findsNothing);
    expect(find.textContaining(warning), findsOneWidget);
    expect(tester.widget<StatusChip>(status).status, 'unavailable');
    expect(
      find.descendant(of: overview, matching: find.text('CPU')),
      findsNothing,
    );
    expect(tester.widget<FilledButton>(action).onPressed, isNull);

    controller.inventory = null;
    controller.inventoryWarning = null;
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('No inventory loaded'), findsOneWidget);
    expect(find.text('Live utilization'), findsNothing);
    expect(find.text('Last observed utilization'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'guest overview preserves long identity and organization at 200%',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final controller = await _controller(() => now);
      const guest = Guest(
        node: 'north-datacenter-compute-node-01',
        vmid: 101,
        kind: 'qemu',
        name: 'Long workload name for the overview layout',
        status: 'running',
        mem: 1024,
        maxMem: 2048,
        pool: 'storage-services-for-the-north-datacenter',
        tags: ['nightly-backup-window', 'production-workloads'],
      );
      controller.inventory = Inventory(
        nodes: const [_node],
        guests: const [guest],
        fetchedAt: now,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark, highContrast: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: GuestPage(
            controller: controller,
            guest: guest,
            profileId: 'lab',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      final identity = find.byKey(const Key('guest-overview-identity'));
      final name = find.descendant(
        of: identity,
        matching: find.text(guest.name),
      );
      expect(
        find.descendant(
          of: identity,
          matching: find.byIcon(Icons.computer_rounded),
        ),
        findsNothing,
      );
      final node = find.textContaining('Node: ${guest.node}');
      for (final text in [name, node]) {
        expect(tester.widget<Text>(text).maxLines, isNull);
        expect(tester.widget<Text>(text).overflow, isNull);
      }
      final scroll = find.descendant(
        of: find.byKey(const Key('guest-overview-list')),
        matching: find.byType(Scrollable),
      );
      for (final label in [
        'Live inventory',
        'Disk usage',
        guest.pool!,
        guest.tags.join(', '),
      ]) {
        final text = find.text(label);
        await tester.scrollUntilVisible(text, 140, scrollable: scroll);
        await tester.pumpAndSettle();
        expect(text.hitTestable(), findsOneWidget);
        expect(tester.widget<Text>(text).maxLines, isNull);
        expect(tester.widget<Text>(text).overflow, isNull);
        expect(tester.takeException(), isNull);
      }
      expect(find.byTooltip('Guest sections').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const Key('guest-primary-action')).hitTestable(),
        findsOneWidget,
      );
    },
  );

  testWidgets('guest and node metrics distinguish stale data from no network', (
    tester,
  ) async {
    var now = DateTime.now();
    final controller = await _controller(() => now, powerAuthorized: true);
    const primary = Key('guest-primary-action');

    await tester.pumpWidget(
      MaterialApp(
        home: GuestPage(
          controller: controller,
          guest: _guest,
          profileId: 'lab',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    final chip = find.byType(StatusChip);
    expect(tester.widget<StatusChip>(chip).lastObserved, isFalse);
    expect(
      tester.widget<FilledButton>(find.byKey(primary)).onPressed,
      isNotNull,
    );
    now = now.add(const Duration(minutes: 3));
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Last observed utilization'), findsOneWidget);
    expect(find.text('Live utilization'), findsNothing);
    expect(tester.widget<StatusChip>(chip).lastObserved, isTrue);
    expect(tester.widget<FilledButton>(find.byKey(primary)).onPressed, isNull);
    expect(
      find.text('A fresh inventory is required — actions are disabled.'),
      findsOneWidget,
    );
    expect(find.textContaining('No default network'), findsNothing);
    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    await tester.pump();
    expect(
      find.text('No default network — actions are disabled.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(find.byKey(primary)).onPressed, isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: NodePage(
          controller: controller,
          node: _node,
          profileId: 'lab',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    expect(find.text('Last observed utilization'), findsOneWidget);
    expect(
      find.text('No default network. Check Wi-Fi or VPN.'),
      findsOneWidget,
    );
    expect(tester.widget<StatusChip>(chip).lastObserved, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'storage evidence stays last observed when storage refresh fails',
    (tester) async {
      final controller = await _controller(DateTime.now);
      await tester.pumpWidget(
        MaterialApp(
          home: StoragePage(
            controller: controller,
            storage: _storage,
            profileId: 'lab',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      expect(
        tester.widget<StatusChip>(find.byType(StatusChip)).lastObserved,
        isFalse,
      );
      controller.storageMessage = 'Could not refresh storage.';
      controller.notifyListeners();
      await tester.pump();
      expect(find.text('Last observed capacity'), findsOneWidget);
      expect(find.text('Could not refresh storage.'), findsOneWidget);
      expect(
        tester.widget<StatusChip>(find.byType(StatusChip)).lastObserved,
        isTrue,
      );
    },
  );

  testWidgets('an open power confirmation cannot outlive fresh inventory', (
    tester,
  ) async {
    var now = DateTime.now();
    final controller = await _controller(() => now, powerAuthorized: true);
    controller.setForeground(false);
    controller.setForeground(true);
    await tester.pumpWidget(
      MaterialApp(
        home: GuestPage(
          controller: controller,
          guest: _guest,
          profileId: 'lab',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('guest-primary-action')));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);

    now = now.add(const Duration(minutes: 2));
    await tester.pump(const Duration(minutes: 2));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('A fresh inventory is required'),
      ),
      findsOneWidget,
    );

    controller.inventory = Inventory(
      nodes: const [_node],
      guests: const [_guest],
      fetchedAt: now,
    );
    controller.notifyListeners();
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
