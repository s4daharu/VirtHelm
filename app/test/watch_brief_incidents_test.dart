import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/incident_center_tab.dart';
import 'package:virthelm/ui/theme.dart';

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _Controller extends AppController {
  _Controller(ProfileRepository repository) : super(repository: repository);
  int refreshes = 0;
  @override
  Future<void> refreshManually() async {
    ++refreshes;
  }
}

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'North lab',
  endpoint: 'https://fixture.invalid',
);

Future<_Controller> _controller() async {
  SharedPreferences.setMockInitialValues({});
  final controller = _Controller(
    ProfileRepository(await SharedPreferences.getInstance(), _Vault()),
  );
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _mount(
  WidgetTester tester,
  _Controller controller, {
  Brightness brightness = Brightness.light,
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(brightness),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => IncidentCenterTab(controller: controller),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'review brief follows the app theme, is unfiltered, and never health: ${brightness.name}',
      (tester) async {
        final controller = await _controller()
          ..active = _profile
          ..inventory = Inventory.fromResources([
            {'type': 'node', 'node': 'north', 'status': 'offline'},
            {'type': 'node', 'node': 'south', 'status': 'offline'},
          ]);
        await _mount(tester, controller, brightness: brightness, scale: 2);
        expect(find.text('North lab / LOCAL REVIEW'), findsOneWidget);
        expect(
          tester
              .widget<Material>(find.byKey(const Key('incident-brief-canvas')))
              .color,
          brightness == Brightness.dark
              ? const Color(0xff151619)
              : const Color(0xfffbf9f6),
        );
        final hero = find.byKey(const Key('incident-review-brief'));
        expect(
          find.descendant(of: hero, matching: find.text('2')),
          findsOneWidget,
        );
        expect(find.text('Local queue, not cluster health.'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final scroll = find.byType(Scrollable).first;
        final search = find.byKey(const Key('incident-search'));
        await tester.scrollUntilVisible(search, 240, scrollable: scroll);
        expect(
          find.widgetWithText(ChoiceChip, 'Needs review (2)'),
          findsOneWidget,
        );
        await tester.enterText(search, 'north');
        await tester.pumpAndSettle();
        final north = find.text('Node north is offline');
        await tester.scrollUntilVisible(north, 240, scrollable: scroll);
        expect(north, findsOneWidget);
        expect(find.text('Node south is offline'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(hero, -300, scrollable: scroll);
        expect(
          find.descendant(of: hero, matching: find.text('2')),
          findsOneWidget,
        );
        expect(controller.refreshes, 0);
      },
    );
  }

  testWidgets(
    'offline retained signals remain evidence, not a fresh review count',
    (tester) async {
      final controller = await _controller()
        ..active = _profile
        ..inventory = Inventory.fromResources([
          {'type': 'node', 'node': 'north', 'status': 'offline'},
        ]);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await _mount(tester, controller);
      expect(find.text('Review count unavailable'), findsOneWidget);
      final warning = find.byKey(const Key('incident-stale-warning'));
      expect(warning, findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('incident-triage-view')),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.widgetWithText(ChoiceChip, 'Needs review'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Node north is offline'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Node north is offline'), findsOneWidget);
      expect(controller.refreshes, 0);
    },
  );

  testWidgets(
    'incomplete storage with an empty fresh inventory never claims zero incidents',
    (tester) async {
      final controller = await _controller()
        ..active = _profile
        ..inventory = Inventory.fromResources([])
        ..storageMessage = 'Synthetic unavailable storage';
      await _mount(tester, controller);
      expect(find.text('Review count unavailable'), findsOneWidget);
      expect(
        find.byKey(const Key('incident-incomplete-review-evidence')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('incident-triage-view')),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.widgetWithText(ChoiceChip, 'Needs review'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Health cannot be confirmed'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('No current incidents'), findsNothing);
      expect(controller.refreshes, 0);
    },
  );

  testWidgets(
    'missing inventory does not render an empty review count as clean',
    (tester) async {
      final controller = await _controller()
        ..active = _profile;
      await _mount(tester, controller);
      final hero = find.byKey(const Key('incident-review-brief'));
      expect(find.descendant(of: hero, matching: find.text('0')), findsNothing);
      expect(find.text('Review count unavailable'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Health cannot be confirmed'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Health cannot be confirmed'), findsOneWidget);
      expect(controller.refreshes, 0);
    },
  );
}
