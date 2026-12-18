import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/guest_list_filter.dart';
import 'package:virthelm/core/guest_saved_view.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'watch-guest-fixture',
  name: 'North lab',
  endpoint: 'https://fixture.invalid',
);

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

class _Controller extends AppController {
  _Controller(ProfileRepository repository, DateTime now)
    : super(repository: repository, inventoryClock: () => now);

  int manualRefreshes = 0;

  @override
  Future<void> refreshManually() async {
    manualRefreshes++;
  }
}

Future<_Controller> _fixture() async {
  SharedPreferences.setMockInitialValues({});
  final now = DateTime.utc(2026, 12, 5, 9, 30);
  final repository = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repository.save(
    _profile,
    const ApiCredentials(tokenId: 'fixture@pve!test', secret: 'fixture'),
  );
  final controller = _Controller(repository, now)
    ..active = _profile
    ..inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'north', 'status': 'online'},
      {'type': 'node', 'node': 'south', 'status': 'online'},
      {
        'type': 'qemu',
        'vmid': 101,
        'name': 'Gateway',
        'node': 'north',
        'status': 'running',
      },
      {
        'type': 'lxc',
        'vmid': 102,
        'name': 'Gateway staging',
        'node': 'south',
        'status': 'stopped',
        'pool': 'team-c',
        'tags': 'lab;service',
      },
    ], fetchedAt: now);
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _mount(
  WidgetTester tester,
  AppController controller, {
  required Brightness brightness,
  bool compact = false,
}) async {
  tester.view.physicalSize = Size(compact ? 320 : 390, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
        child: child!,
      ),
      home: ListenableBuilder(
        listenable: controller,
        builder: (_, _) => ShellPage(controller: controller),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _inGuests(Finder target) =>
    find.descendant(of: find.byType(GuestInventoryTab), matching: target);

Finder _guestKey(String key) => _inGuests(find.byKey(Key(key)));

Finder _guestScroll() => find
    .descendant(
      of: _inGuests(find.byType(CustomScrollView)),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _select(WidgetTester tester, String label) async {
  final destination = find.byWidgetPredicate(
    (widget) => widget is NavigationDestination && widget.label == label,
  );
  await tester.tap(destination);
  await tester.pumpAndSettle();
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'Guests palette is scoped to the selected tab: ${brightness.name}',
      (tester) async {
        final controller = await _fixture();
        await _mount(tester, controller, brightness: brightness, compact: true);
        final palette = brightness == Brightness.dark
            ? const Color(0xff151619)
            : const Color(0xfffbf9f6);
        final base = virthelmTheme(brightness).scaffoldBackgroundColor;
        Color canvas(Finder finder) =>
            Theme.of(tester.element(finder)).scaffoldBackgroundColor;
        final bar = find.byType(NavigationBar);

        await _select(tester, 'Guests');
        expect(canvas(_guestKey('guest-search')), palette);
        expect(canvas(bar), palette);

        await _select(tester, 'Tasks');
        expect(canvas(bar), base);
        await _select(tester, 'Settings');
        expect(canvas(bar), base);
        await _select(tester, 'Guests');
        expect(canvas(bar), palette);
        expect(controller.manualRefreshes, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('compact inventory presents a flat named roster and controls', (
    tester,
  ) async {
    final controller = await _fixture();
    await _mount(
      tester,
      controller,
      brightness: Brightness.dark,
      compact: true,
    );
    await _select(tester, 'Guests');

    for (final key in [
      'guest-search',
      'guest-filter-button',
      'guest-views-button',
      'guest-provision-button',
    ]) {
      final finder = _guestKey(key);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      expect(finder.hitTestable(), findsOneWidget);
      expect(tester.getSize(finder).height, greaterThanOrEqualTo(48));
    }
    expect(_inGuests(find.text('2 workloads')), findsOneWidget);
    expect(_inGuests(find.text('Live')), findsOneWidget);
    final title = _inGuests(find.text('Gateway staging'));
    final row = _inGuests(find.widgetWithText(ListTile, 'Gateway staging'));
    await tester.scrollUntilVisible(title, 160, scrollable: _guestScroll());
    await Scrollable.ensureVisible(tester.element(title), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(title.hitTestable(), findsOneWidget);
    expect(find.ancestor(of: row, matching: find.byType(Card)), findsNothing);
    expect(
      find.descendant(
        of: row,
        matching: find.textContaining(
          RegExp(r'^stopped$', caseSensitive: false),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.textContaining('LXC • 102 • south'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.byTooltip('Add to favorites')),
      findsOneWidget,
    );
    expect(controller.manualRefreshes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'saved view survives tab switches and opens its exact typed guest',
    (tester) async {
      final controller = await _fixture();
      const saved = SavedGuestView(
        id: 'south',
        name: 'South stop list',
        search: 'Gateway',
        status: 'stopped',
        kind: GuestKindFilter.lxc,
        node: 'south',
        tag: 'lab',
        pool: 'team-c',
        sort: GuestSort.vmid,
      );
      await controller.saveGuestView(saved, expectedProfileId: _profile.id);
      await _mount(tester, controller, brightness: Brightness.light);
      await _select(tester, 'Guests');
      final tab = find.byType(GuestInventoryTab, skipOffstage: false);
      final state = tester.state(tab);
      final generation = controller.connectionGeneration;

      await tester.tap(_guestKey('guest-views-button'));
      await tester.pumpAndSettle();
      final savedView = find.text('South stop list');
      expect(
        Theme.of(tester.element(savedView)).scaffoldBackgroundColor,
        virthelmTheme(Brightness.light).scaffoldBackgroundColor,
      );
      await tester.tap(savedView);
      await tester.pumpAndSettle();
      await _select(tester, 'Home');
      await _select(tester, 'Guests');

      expect(tester.state(tab), same(state));
      expect(_inGuests(find.text('View: South stop list')), findsOneWidget);
      expect(_inGuests(find.text('1 workload')), findsOneWidget);
      expect(_inGuests(find.widgetWithText(ListTile, 'Gateway')), findsNothing);
      expect(
        tester.widget<TextField>(_guestKey('guest-search')).controller?.text,
        'Gateway',
      );
      expect(controller.guestSavedViews.single.toJson(), saved.toJson());

      final title = _inGuests(find.text('Gateway staging'));
      await tester.scrollUntilVisible(title, 150, scrollable: _guestScroll());
      await Scrollable.ensureVisible(tester.element(title), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(title);
      await tester.pumpAndSettle();
      final details = find.byType(GuestPage);
      final page = tester.widget<GuestPage>(details);
      expect(
        (
          page.guest.node,
          page.guest.kind,
          page.guest.vmid,
          page.profileId,
          page.generation,
        ),
        ('south', 'lxc', 102, _profile.id, generation),
      );
      expect(
        Theme.of(tester.element(details)).scaffoldBackgroundColor,
        virthelmTheme(Brightness.light).scaffoldBackgroundColor,
      );
      expect(controller.manualRefreshes, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('filters and provisioning keep their existing palette', (
    tester,
  ) async {
    final controller = await _fixture();
    await _mount(tester, controller, brightness: Brightness.dark);
    await _select(tester, 'Guests');
    final base = virthelmTheme(Brightness.dark).scaffoldBackgroundColor;

    await tester.tap(_guestKey('guest-filter-button'));
    await tester.pumpAndSettle();
    final apply = find.byKey(const Key('guest-filter-apply'));
    expect(Theme.of(tester.element(apply)).scaffoldBackgroundColor, base);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(_guestKey('guest-provision-button'));
    await tester.pumpAndSettle();
    final chooser = find.byKey(const Key('guest-create-qemu'));
    expect(Theme.of(tester.element(chooser)).scaffoldBackgroundColor, base);
    await tester.tap(chooser);
    await tester.pumpAndSettle();
    final editor = find.byKey(const Key('qemu-create-node'));
    expect(Theme.of(tester.element(editor)).scaffoldBackgroundColor, base);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(_guestKey('guest-search').hitTestable(), findsOneWidget);
    expect(controller.manualRefreshes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pull to refresh requests once without clearing the search', (
    tester,
  ) async {
    final controller = await _fixture();
    await _mount(tester, controller, brightness: Brightness.light);
    await _select(tester, 'Guests');

    await tester.enterText(_guestKey('guest-search'), 'staging');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(_inGuests(find.text('1 workload')), findsOneWidget);
    expect(controller.manualRefreshes, 0);

    await tester.fling(
      _inGuests(find.byType(CustomScrollView)),
      const Offset(0, 350),
      1000,
    );
    await tester.pumpAndSettle();
    expect(controller.manualRefreshes, 1);
    expect(_inGuests(find.text('1 workload')), findsOneWidget);
    expect(
      tester.widget<TextField>(_guestKey('guest-search')).controller?.text,
      'staging',
    );
    expect(tester.takeException(), isNull);
  });
}
