import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Use the pinned platform interface to hold a real queued preferences write.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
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

class _HeldPreferenceStore extends InMemorySharedPreferencesStore {
  _HeldPreferenceStore() : super.withData({});
  final entered = Completer<void>();
  final release = Completer<void>();
  final writes = <String>[];
  int reads = 0;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    writes.add(key);
    if (key == 'flutter.ui_refresh_v1') {
      entered.complete();
      await release.future;
    }
    return super.setValue(type, key, value);
  }

  @override
  Future<Map<String, Object>> getAll() {
    reads++;
    return super.getAll();
  }
}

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
  int savedConnectionChecks = 0;

  @override
  Future<ConnectionCheckResult> testSavedConnection(String profileId) async {
    savedConnectionChecks++;
    throw StateError('No connection test was approved.');
  }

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
  SharedPreferences? prefs,
}) async {
  if (prefs == null) SharedPreferences.setMockInitialValues({});
  final repository = ProfileRepository(
    prefs ?? await SharedPreferences.getInstance(),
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
  for (final brightness in Brightness.values) {
    testWidgets(
      'settings directory and TLS review stay legible at 320dp and 200% ($brightness)',
      (tester) async {
        _viewport(tester, 320);
        final controller = await _mount(
          tester,
          brightness: brightness,
          scale: 2,
        );
        const profile = ConnectionProfile(
          id: 'isolated',
          name: 'Isolated fixture',
          endpoint:
              'https://long-connection-name.identity-confirmation.example.invalid:8443',
          allowInvalidCertificates: true,
        );
        controller.profiles = const [_lab, profile];
        final directory = find.byKey(const Key('settings-list'));
        expect(
          find.descendant(of: directory, matching: find.byType(Card)),
          findsNothing,
        );
        await _tapCentered(tester, find.byKey(const Key('manage-connections')));
        await tester.pumpAndSettle();
        final record = find.byKey(const ValueKey('connection-card-isolated'));
        final scroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(record, 160, scrollable: scroll);
        final address = find.descendant(
          of: record,
          matching: find.text(profile.endpoint),
        );
        expect(tester.widget<Text>(address).maxLines, isNull);
        expect(
          tester.widget<Text>(address).overflow,
          isNot(TextOverflow.ellipsis),
        );
        expect(
          find.descendant(of: record, matching: find.text('TLS UNVERIFIED')),
          findsOneWidget,
        );
        final test = find.byKey(const ValueKey('connection-test-isolated'));
        await _tapCentered(tester, test);
        await tester.pumpAndSettle();
        expect(
          find.text('Test without certificate verification?'),
          findsOneWidget,
        );
        await _tapCentered(tester, find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(controller.active, _lab);
        expect(controller.savedConnectionChecks, 0);
        expect(controller.policyWrites, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'covering and uncovering a queued review permanently retires Apply',
    (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _HeldPreferenceStore();
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
      });
      final prefs = await SharedPreferences.getInstance();
      final controller = await _mount(tester, connected: false, prefs: prefs);
      await _open(tester, 'appearance');
      final entry = find.byKey(const Key('settings-appearance-portability'));
      await tester.scrollUntilVisible(
        entry,
        160,
        scrollable: _list('settings-detail-list'),
      );
      await _tapCentered(tester, entry);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('settings-portability-input')),
        jsonEncode({
          'format': 'virthelm-ui-settings',
          'version': 1,
          'preferences': {
            'theme': 'dark',
            'highContrast': false,
            'reduceMotion': false,
            'showNodeMetrics': true,
          },
        }),
      );
      await tester.pumpAndSettle();
      await _tapCentered(
        tester,
        find.byKey(const Key('settings-portability-preview')),
      );
      await tester.pumpAndSettle();
      final apply = find.byKey(
        const ValueKey('settings-portability-apply-theme'),
      );
      final routeContext = tester.element(
        find.byKey(const Key('settings-portability-input')),
      );
      final blocked = controller.repository.setAutoRefreshPreference(
        AutoRefreshPreference.every30Seconds,
      );
      await tester.pump();
      await store.entered.future;

      await _tapCentered(tester, apply);
      await tester.pumpAndSettle();
      expect(find.text('Saving Theme…'), findsOneWidget);
      expect(store.writes, ['flutter.ui_refresh_v1']);
      unawaited(
        showDialog<void>(
          context: routeContext,
          builder: (_) => const AlertDialog(title: Text('Cover review')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cover review'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Saving Theme…'), findsOneWidget);
      store.release.complete();
      await blocked;
      await tester.pumpAndSettle();
      expect(store.writes, ['flutter.ui_refresh_v1']);
      expect(
        store.reads,
        1,
        reason: 'a stale permit does not trigger read-back',
      );
      expect(
        prefs.getString('ui_theme_v1'),
        isNull,
        reason: 'no optimistic cache write',
      );
      expect(controller.themePreference, AppThemePreference.system);
      expect(
        find.text(
          'Current settings changed or this preview expired. Preview again.',
        ),
        findsOneWidget,
      );
      expect(apply, findsNothing);
    },
  );

  for (final connected in [false, true]) {
    testWidgets(
      'appearance preview is read-only and Apply changes one field (connected: $connected)',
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
        expect(find.text('Apply all'), findsNothing);
        expect(stored(), before, reason: 'paste and preview are read-only');
        expect(controller.active, activeBefore);
        expect(controller.connectionGeneration, generationBefore);
        expect(controller.themePreference, AppThemePreference.light);
        expect(controller.showNodeMetrics, isFalse);
        expect(controller.highContrast, isFalse);
        final (field, key, value, label) = connected
            ? ('theme', 'ui_theme_v1', 'dark', 'Theme')
            : (
                'showNodeMetrics',
                'ui_node_metrics_v1',
                true,
                'Show node metrics',
              );
        final apply = find.byKey(ValueKey('settings-portability-apply-$field'));
        await _tapCentered(tester, apply);
        await tester.pumpAndSettle();
        expect(
          find.text(
            '$label saved. Preview again before applying another setting.',
          ),
          findsOneWidget,
        );
        expect(stored(), {...before, key: value});
        expect(
          controller.themePreference,
          connected ? AppThemePreference.dark : AppThemePreference.light,
        );
        expect(controller.showNodeMetrics, !connected);
        expect(controller.highContrast, isFalse);
        expect(controller.reduceMotion, isFalse);
        expect(controller.active, activeBefore);
        expect(controller.connectionGeneration, generationBefore);
        expect(controller.policyWrites, 0);
        expect(
          find.byKey(const ValueKey('settings-portability-apply-highContrast')),
          findsNothing,
        );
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
