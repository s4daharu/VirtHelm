import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/foreground_notifications.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';

const _lab = ConnectionProfile(
  id: 'lab',
  name: 'Home lab',
  endpoint: 'https://example.invalid',
);

class _EmptyVault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _SettingsController extends AppController {
  _SettingsController(ProfileRepository repository)
    : super(repository: repository);

  int generation = 0;
  int policyWrites = 0;

  @override
  int get connectionGeneration => generation;

  @override
  Future<bool> setForegroundNotificationPolicy(
    ForegroundNotificationPolicy policy, {
    required String expectedProfileId,
  }) async {
    policyWrites++;
    return super.setForegroundNotificationPolicy(
      policy,
      expectedProfileId: expectedProfileId,
    );
  }
}

Finder _openSection(String section) =>
    find.byKey(ValueKey('settings-open-$section'));
Finder _list(String key) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.byType(Scrollable),
);

void _viewport(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<_SettingsController> _mount(
  WidgetTester tester, {
  double scale = 1,
  Brightness brightness = Brightness.light,
  bool connected = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final repository = ProfileRepository(
    await SharedPreferences.getInstance(),
    _EmptyVault(),
  );
  final controller = _SettingsController(repository);
  addTearDown(controller.dispose);
  if (connected) {
    await repository.save(
      _lab,
      const ApiCredentials(tokenId: 'reader@pve!test', secret: 'fixture'),
    );
    controller.active = _lab;
    controller.profiles = const [_lab];
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(brightness, highContrast: true),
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
  tester
      .widget<NavigationBar>(find.byType(NavigationBar))
      .onDestinationSelected!(4);
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _open(WidgetTester tester, String section) async {
  await tester.scrollUntilVisible(
    _openSection(section),
    160,
    scrollable: _list('settings-list'),
  );
  await _tapCentered(tester, _openSection(section));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('settings-back')).hitTestable(), findsOneWidget);
}

Future<void> _tapCentered(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.40);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
}

void main() {
  for (final connected in [false, true]) {
    testWidgets(
      'appearance portability stays local and read-only (connected: $connected)',
      (tester) async {
        _viewport(tester, 320);
        final controller = await _mount(tester, scale: 2, connected: connected);
        await controller.setThemePreference(AppThemePreference.light);
        await controller.setShowNodeMetrics(false);
        await tester.pumpAndSettle();
        final prefs = await SharedPreferences.getInstance();
        Map<String, Object?> stored() => {
          for (final key in prefs.getKeys()) key: prefs.get(key),
        };
        final before = stored();
        final activeBefore = controller.active;
        final generationBefore = controller.connectionGeneration;
        await _open(tester, 'appearance');
        final entry = find.byKey(const Key('settings-appearance-portability'));
        Future<void> openPortability() async {
          await tester.scrollUntilVisible(
            entry,
            180,
            scrollable: _list('settings-detail-list'),
          );
          await _tapCentered(tester, entry);
          await tester.pumpAndSettle();
          expect(find.text('Appearance settings'), findsOneWidget);
        }

        await openPortability();
        final export = find.text('Export appearance settings');
        await _tapCentered(tester, export);
        await tester.pumpAndSettle();
        expect(
          jsonDecode(
            tester.widget<SelectableText>(find.byType(SelectableText)).data!,
          ),
          {
            'format': 'virthelm-ui-settings',
            'version': 1,
            'preferences': {
              'theme': 'light',
              'highContrast': false,
              'reduceMotion': false,
              'showNodeMetrics': false,
            },
          },
        );
        for (final privateText in [
          _lab.name,
          _lab.endpoint,
          'reader@pve!test',
        ]) {
          expect(find.textContaining(privateText), findsNothing);
        }
        await _tapCentered(tester, export);
        await tester.pumpAndSettle();

        final paste = find.byKey(const Key('settings-portability-input'));
        final preview = find.byKey(const Key('settings-portability-preview'));
        await tester.ensureVisible(paste);
        await tester.enterText(
          paste,
          jsonEncode({
            'format': 'virthelm-ui-settings',
            'version': 1,
            'preferences': {
              'theme': 'dark',
              'highContrast': true,
              'reduceMotion': false,
              'showNodeMetrics': true,
            },
          }),
        );
        await tester.pumpAndSettle();
        await _tapCentered(tester, preview);
        await tester.pumpAndSettle();
        final change = find.text('Proposed: Dark');
        await Scrollable.ensureVisible(tester.element(change), alignment: 0.4);
        await tester.pumpAndSettle();
        expect(change.hitTestable(), findsOneWidget);
        expect(find.text('Apply'), findsNothing);
        expect(stored(), before);
        expect(controller.active, activeBefore);
        expect(controller.connectionGeneration, generationBefore);
        expect(controller.themePreference, AppThemePreference.light);
        expect(controller.showNodeMetrics, isFalse);
        expect(controller.highContrast, isFalse);
        expect(controller.policyWrites, 0);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings-back')), findsOneWidget);
        await openPortability();
        expect(find.text('Proposed: Dark'), findsNothing);
        final editor = tester.widget<EditableText>(
          find.descendant(of: paste, matching: find.byType(EditableText)),
        );
        expect(editor.controller.text, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (width, brightness) in const [
    (320.0, Brightness.light),
    (360.0, Brightness.dark),
    (393.0, Brightness.light),
    (412.0, Brightness.dark),
  ]) {
    testWidgets(
      'settings sections fit ${width.toInt()}dp at 200% ($brightness)',
      (tester) async {
        _viewport(tester, width);
        await _mount(tester, scale: 2, brightness: brightness);
        expect(
          find.byKey(const Key('manage-connections')).hitTestable(),
          findsOneWidget,
        );
        const lastControls = <String, String>{
          'appearance': 'reduce-motion-preference',
          'home': 'node-metrics-preference',
          'notifications': 'incident-notification-lock-screen-privacy',
          'offline': 'offline-inventory-preference',
        };
        for (final section in [
          'appearance',
          'home',
          'notifications',
          'offline',
          'privacy',
          'about',
        ]) {
          await _open(tester, section);
          final list = _list('settings-detail-list');
          final key = lastControls[section];
          if (key != null) {
            final control = find.byKey(Key(key));
            await tester.scrollUntilVisible(control, 180, scrollable: list);
            if (section == 'notifications') {
              await _tapCentered(tester, control);
              await tester.pumpAndSettle();
              expect(
                find.text('Show generic VirtHelm alert').hitTestable(),
                findsOneWidget,
              );
              await tester.binding.handlePopRoute();
              await tester.pumpAndSettle();
              expect(find.byKey(const Key('settings-back')), findsOneWidget);
            }
          } else {
            final label = section == 'privacy'
                ? 'Protected by design'
                : 'Open-source licenses';
            await tester.scrollUntilVisible(
              find.text(label),
              140,
              scrollable: list,
            );
          }
          expect(tester.takeException(), isNull, reason: section);
          await tester.tap(find.byTooltip('Back to Settings'));
          await tester.pumpAndSettle();
        }
      },
    );
  }

  testWidgets('Android Back restores the settings index scroll position', (
    tester,
  ) async {
    _viewport(tester, 320);
    await _mount(tester, scale: 2);
    final index = find.byKey(const Key('settings-list'));
    await _open(tester, 'about');
    expect(index, findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(index, findsOneWidget);
    expect(
      _openSection('about').hitTestable(at: Alignment.topCenter),
      findsOneWidget,
    );
    expect(
      tester.state<ScrollableState>(_list('settings-list')).position.pixels,
      greaterThan(0),
    );

    await _open(tester, 'about');
    final licenses = find.text('Open-source licenses');
    await tester.scrollUntilVisible(
      licenses,
      140,
      scrollable: _list('settings-detail-list'),
    );
    await _tapCentered(tester, licenses);
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings-detail-list')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('incident notification opens Incidents above no settings route', (
    tester,
  ) async {
    final controller = await _mount(tester);
    await _open(tester, 'notifications');
    controller.requestIncidentCenter();
    await tester.pumpAndSettle();
    expect(find.text('Incident center').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Back to Settings').hitTestable(), findsNothing);
    expect(
      Navigator.of(tester.element(find.byType(ShellPage))).canPop(),
      isFalse,
    );
  });

  testWidgets('device privacy is still available without a connection', (
    tester,
  ) async {
    await _mount(tester, connected: false);
    await _open(tester, 'notifications');
    expect(find.textContaining('No active connection.'), findsOneWidget);
    final foreground = find.byKey(
      const Key('foreground-incident-notifications'),
    );
    expect(tester.widget<SwitchListTile>(foreground).onChanged, isNull);
    final control = find.byKey(
      const Key('incident-notification-lock-screen-privacy'),
    );
    await tester.scrollUntilVisible(
      control,
      180,
      scrollable: _list('settings-detail-list'),
    );
    expect(
      tester
          .widget<DropdownButton<IncidentNotificationLockScreenPrivacy>>(
            control,
          )
          .onChanged,
      isNotNull,
    );
  });

  testWidgets(
    'quiet-hour dialog cannot apply after reconnecting to the same lab',
    (tester) async {
      final controller = await _mount(tester);
      controller.foregroundNotificationPolicy =
          const ForegroundNotificationPolicy(
            enabled: true,
            quietHoursEnabled: true,
          );
      await _open(tester, 'notifications');
      final start = find.byKey(const Key('incident-notification-quiet-start'));
      await tester.scrollUntilVisible(
        start,
        140,
        scrollable: _list('settings-detail-list'),
      );
      await _tapCentered(tester, start);
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
      final navigator = Navigator.of(
        tester.element(find.byType(TimePickerDialog)),
      );
      controller.generation++;
      navigator.pop(const TimeOfDay(hour: 21, minute: 30));
      await tester.pumpAndSettle();
      expect(controller.policyWrites, 0);
      expect(controller.foregroundNotificationPolicy.quietStartMinute, 22 * 60);

      await _tapCentered(tester, start);
      await tester.pumpAndSettle();
      navigator.pop(const TimeOfDay(hour: 21, minute: 30));
      await tester.pumpAndSettle();
      expect(controller.policyWrites, 1);
      expect(
        controller.foregroundNotificationPolicy.quietStartMinute,
        21 * 60 + 30,
      );
    },
  );
}
