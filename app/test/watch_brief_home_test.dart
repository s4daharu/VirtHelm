import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';
import 'package:virthelm/ui/watch_brief_review.dart';

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

class _Fixture extends AppController {
  _Fixture(ProfileRepository repository, this.now)
    : super(repository: repository, inventoryClock: () => now);
  final DateTime now;
  int refreshes = 0;

  @override
  Future<void> refreshManually() async {
    refreshes++;
  }
}

Future<_Fixture> _fixture({bool offlineNode = false}) async {
  SharedPreferences.setMockInitialValues({});
  final time = DateTime.utc(2026, 12, 5, 9, 30);
  final controller =
      _Fixture(
          ProfileRepository(await SharedPreferences.getInstance(), _Vault()),
          time,
        )
        ..active = const ConnectionProfile(
          id: 'fixture',
          name: 'North Lab',
          endpoint: 'https://fixture.invalid',
        )
        ..inventory = Inventory(
          nodes: [
            Node(
              name: 'sample-node',
              status: offlineNode ? 'offline' : 'online',
            ),
          ],
          guests: const [],
          fetchedAt: time,
        );
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _mount(
  WidgetTester tester,
  AppController controller, {
  double scale = 1,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: AnimatedBuilder(
        animation: controller,
        builder: (_, _) => ShellPage(controller: controller),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _brief => find.byKey(const Key('overview-incident-summary'));

void main() {
  testWidgets('shared brief count separates limited evidence from known zero', (
    _,
  ) async {
    final controller = await _fixture();
    expect(watchBriefReviewCount(controller, 0), 0);
    controller.refreshing = true;
    expect(watchBriefReviewCount(controller, 0), isNull);
    expect(watchBriefReviewCount(controller, 2), 2);
    controller.refreshing = false;
    controller.inventoryWarning = 'Incomplete inventory.';
    expect(watchBriefReviewCount(controller, 0), isNull);
    controller.inventoryWarning = null;
    controller.storageMessage = 'Incomplete storage.';
    expect(watchBriefReviewCount(controller, 0), isNull);
    controller.storageMessage = null;
    controller.inventory = Inventory(
      nodes: const [],
      guests: const [],
      fetchedAt: controller.now,
      malformedGuestRecords: 1,
    );
    expect(watchBriefReviewCount(controller, 0), isNull);
    expect(watchBriefReviewCount(controller, 2), 2);
    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    expect(watchBriefReviewCount(controller, 2), isNull);
    controller.setForeground(false);
    expect(watchBriefReviewCount(controller, 2), isNull);
    expect(controller.refreshes, 0);
  });

  testWidgets('Home leads with unreviewed visible signals, not all incidents', (
    tester,
  ) async {
    final controller = await _fixture(offlineNode: true);
    await _mount(tester, controller);
    final number = find.byKey(const Key('home-review-count'));
    expect(tester.widget<Text>(number).data, '1');
    expect(
      tester.getTopLeft(_brief).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('home-observation-summary'))).dy,
      ),
    );
    expect(
      controller.setIncidentAcknowledged(
        controller.currentIncidentTriage.single,
        true,
        expectedSession: controller.incidentReviewSession!,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(number).data, '0');
    expect(find.textContaining('1 critical'), findsOneWidget);
    expect(find.text('Review status is not cluster health.'), findsOneWidget);
    await tester.tap(find.text('Open Incidents'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      3,
    );
    expect(controller.currentIncidentTriage.single.isAcknowledged, isTrue);
    expect(controller.refreshes, 0);
  });

  testWidgets(
    'pilot shell switches its palette without rebuilding tab states',
    (tester) async {
      final controller = await _fixture();
      await _mount(tester, controller, brightness: Brightness.dark);
      final bar = find.byType(NavigationBar);
      Color canvas() => Theme.of(tester.element(bar)).scaffoldBackgroundColor;
      final guestTab = find.byType(GuestInventoryTab, skipOffstage: false);
      final guestState = tester.state(guestTab);
      expect(canvas(), const Color(0xff151619));
      await tester.tap(find.text('Guests'));
      await tester.pumpAndSettle();
      expect(canvas(), const Color(0xff151619));
      expect(tester.state(guestTab), same(guestState));
      await tester.tap(find.text('Tasks'));
      await tester.pumpAndSettle();
      expect(canvas(), virthelmTheme(Brightness.dark).scaffoldBackgroundColor);
      expect(tester.state(guestTab), same(guestState));
      await tester.tap(find.text('Incidents'));
      await tester.pumpAndSettle();
      expect(canvas(), const Color(0xff151619));
      expect(tester.state(guestTab), same(guestState));
      expect(controller.refreshes, 0);
    },
  );

  testWidgets('No Home review count is inferred from an absent snapshot', (
    tester,
  ) async {
    final controller = await _fixture();
    controller.inventory = null;
    await _mount(tester, controller);
    expect(_brief, findsNothing);
    expect(find.text('No live inventory'), findsOneWidget);
    expect(controller.refreshes, 0);
  });

  testWidgets(
    'Stale and incomplete coverage both remain visible at large text',
    (tester) async {
      final controller = await _fixture();
      controller.inventory = Inventory(
        nodes: const [],
        guests: const [],
        fetchedAt: controller.now.subtract(const Duration(hours: 1)),
      );
      controller.serverTaskMessage = 'Task history is incomplete.';
      await _mount(tester, controller, scale: 2, brightness: Brightness.dark);
      expect(find.byKey(const Key('home-review-count')), findsNothing);
      expect(find.text('Review count unavailable'), findsOneWidget);
      final list = find
          .descendant(
            of: find.byKey(const Key('home-overview-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.textContaining('PARTIAL COVERAGE'),
        70,
        scrollable: list,
      );
      expect(find.textContaining('MAY BE STALE'), findsOneWidget);
      expect(find.text('Review status is not cluster health.'), findsOneWidget);
      final open = find.text('Open Incidents');
      await tester.scrollUntilVisible(open.hitTestable(), 80, scrollable: list);
      await tester.pumpAndSettle();
      expect(open.hitTestable(), findsOneWidget);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        3,
      );
      expect(tester.takeException(), isNull);
      expect(controller.refreshes, 0);
    },
  );
}
