import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_inventory.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/cached_resource_details.dart';
import 'package:virthelm/ui/node_browser_page.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'Test lab',
  endpoint: 'https://fixture.invalid',
);
const _longNodeName = 'lab-node-with-a-long-identity-19';
const _nodes = [
  Node(name: 'lab-node-online', status: 'online'),
  Node(name: _longNodeName, status: 'offline', cpu: 0.12),
];
final _now = DateTime.utc(2026, 12, 18);

Future<AppController> _controller() async {
  SharedPreferences.setMockInitialValues({});
  final repository = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repository.save(
    _profile,
    const ApiCredentials(tokenId: 'me@pve!test', secret: 'fake'),
  );
  final controller =
      AppController(repository: repository, inventoryClock: () => _now)
        ..active = _profile
        ..inventory = Inventory(
          nodes: _nodes,
          guests: const [],
          fetchedAt: _now,
        );
  addTearDown(controller.dispose);
  return controller;
}

Widget _browser(AppController controller) => NodeBrowserPage(
  controller: controller,
  profileId: _profile.id,
  generation: controller.connectionGeneration,
);

Future<void> _mount(
  WidgetTester tester,
  Widget home,
  ThemeData theme, {
  bool compact = false,
}) async {
  if (compact) {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: compact
          ? (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            )
          : null,
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _list => find.byKey(const Key('node-browser-list'));
Finder get _search => find.byKey(const Key('node-browser-search'));

void main() {
  const palettes = [
    (Brightness.light, false, Color(0xfffbf9f6), Color(0xff3c5268)),
    (Brightness.dark, false, Color(0xff151619), Color(0xffb6c8db)),
    (Brightness.dark, true, Colors.black, Color(0xffb6c8db)),
  ];
  for (final (brightness, amoled, canvas, positive) in palettes) {
    testWidgets(
      'Nodes uses Watch Brief in ${amoled ? 'AMOLED high contrast' : brightness.name}',
      (tester) async {
        final controller = await _controller();
        final base = virthelmTheme(
          brightness,
          amoled: amoled,
          highContrast: amoled,
        );
        await _mount(tester, _browser(controller), base);
        final listTheme = Theme.of(tester.element(_list));
        expect(listTheme.scaffoldBackgroundColor, canvas);
        expect(listTheme.extension<VirtHelmStatusColors>()!.positive, positive);
        expect(listTheme.colorScheme.error, base.colorScheme.error);
        if (amoled) {
          expect(listTheme.dividerColor, listTheme.colorScheme.outline);
        }
      },
    );
  }

  testWidgets('Browse nodes retains actions and Back at 320dp and 200% text', (
    tester,
  ) async {
    final controller = await _controller();
    final base = virthelmTheme(Brightness.dark);
    await _mount(
      tester,
      ShellPage(controller: controller),
      base,
      compact: true,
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
    await tester.tap(browse);
    await tester.pumpAndSettle();

    await tester.enterText(_search, 'OFFLINE');
    await tester.pumpAndSettle();
    expect(find.text('1 OF 2 VISIBLE'), findsOneWidget);
    final row = find.widgetWithText(NodeInventoryTile, _longNodeName);
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.byType(Card)), findsNothing);
    final star = find.byTooltip('Add $_longNodeName to node favorites');
    await tester.ensureVisible(star);
    await tester.pumpAndSettle();
    expect(tester.getSize(star).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(find.byType(NodePage), findsNothing);
    expect(
      find.byTooltip('Remove $_longNodeName from node favorites'),
      findsOneWidget,
    );
    expect(controller.favoriteNodes, {_longNodeName});

    final identity = find.text(_longNodeName);
    await tester.ensureVisible(identity);
    await tester.pumpAndSettle();
    await tester.tap(identity);
    await tester.pumpAndSettle();
    final detail = find.byType(NodePage);
    expect(tester.widget<NodePage>(detail).node.name, _longNodeName);
    expect(
      Theme.of(tester.element(detail)).scaffoldBackgroundColor,
      base.scaffoldBackgroundColor,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_search).controller!.text, 'OFFLINE');
    expect(find.text('1 OF 2 VISIBLE'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(home, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Cached list keeps warnings and opens only the saved node', (
    tester,
  ) async {
    final controller = await _controller();
    controller
      ..inventory = null
      ..offlineInventoryEnabled = true
      ..cachedInventory = OfflineInventorySnapshot(
        fetchedAt: _now,
        nodes: const [
          OfflineInventoryNode(name: 'saved-node', status: 'online'),
        ],
        guests: const [],
      );
    await _mount(tester, _browser(controller), virthelmTheme(Brightness.light));
    final evidence = find.byKey(const Key('node-browser-evidence'));
    expect(
      tester.getTopLeft(evidence).dy,
      lessThan(tester.getTopLeft(_search).dy),
    );
    expect(find.text('Cached node list'), findsOneWidget);
    expect(find.byTooltip('Add saved-node to node favorites'), findsNothing);
    expect(find.textContaining('CPU '), findsNothing);
    expect(find.textContaining('metrics unavailable'), findsOneWidget);
    await tester.tap(find.text('saved-node'));
    await tester.pumpAndSettle();
    final details = find.byType(CachedResourceDetails);
    expect(
      tester.widget<CachedResourceDetails>(details).node!.name,
      'saved-node',
    );
    expect(find.byType(NodePage), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(evidence, findsOneWidget);
    expect(find.text('saved-node'), findsOneWidget);
  });
}
