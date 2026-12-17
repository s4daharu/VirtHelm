import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The pinned transitive platform interface lets this fixture reproduce the
// real legacy SharedPreferences optimistic cache with a failing native store.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_portability.dart';
import 'package:virthelm/core/profile_repository.dart';

const incoming = (
  theme: AppThemePreference.dark,
  highContrast: true,
  reduceMotion: true,
  showNodeMetrics: false,
);

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async =>
      fail('unexpected vault store');
  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      fail('unexpected vault read');
  @override
  Future<void> remove(String id) async => fail('unexpected vault removal');
}

class _Store extends InMemorySharedPreferencesStore {
  _Store() : super.withData({'flutter.ui_theme_v1': 'light'});
  final writes = <({String key, Object value})>[];
  int reads = 0;
  bool rejectWrites = false;
  bool failReadBack = false;
  bool throwAfterWrite = false;
  Completer<void>? delayWrite;
  Completer<void>? writeStarted;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writes.add((key: key, value: value));
    if (writeStarted case final start? when !start.isCompleted) {
      start.complete();
    }
    await delayWrite?.future;
    if (rejectWrites) return false;
    final stored = await super.setValue(valueType, key, value);
    if (throwAfterWrite) throw StateError('lost confirmation');
    return stored;
  }

  @override
  Future<Map<String, Object>> getAll() async {
    reads++;
    if (failReadBack) throw StateError('local storage unavailable');
    return super.getAll();
  }
}

Future<
  ({
    AppController controller,
    SharedPreferences prefs,
    _Store store,
    List<String> sideEffects,
  })
>
_setup() async {
  final previous = SharedPreferencesStorePlatform.instance;
  final store = _Store();
  SharedPreferencesStorePlatform.instance = store;
  SharedPreferences.resetStatic();
  addTearDown(() {
    SharedPreferencesStorePlatform.instance = previous;
    SharedPreferences.resetStatic();
  });
  final prefs = await SharedPreferences.getInstance();
  final sideEffects = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final channel in [
    const MethodChannel('com.s4daharu.virthelm/incident_notifications'),
    const MethodChannel('com.s4daharu.virthelm/health_widget'),
    const MethodChannel('com.s4daharu.virthelm/background_checks'),
  ]) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      sideEffects.add('${channel.name}:${call.method}');
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }
  final controller = AppController(
    repository: ProfileRepository(prefs, _Vault()),
    gatewayFactory: (_, _) => fail('unexpected gateway request'),
  )..themePreference = AppThemePreference.light;
  addTearDown(controller.dispose);
  return (
    controller: controller,
    prefs: prefs,
    store: store,
    sideEffects: sideEffects,
  );
}

PortableSettingsPreview _review(AppController controller) =>
    previewPortableSettings(
          exportPortableSettings(incoming),
          current: controller.displayPreferences,
          observationRevision: controller.displayPreferenceRevision,
        )
        as PortableSettingsPreview;

Future<PortableSettingsApplyOutcome> _apply(
  AppController controller,
  PortableSetting field,
  PortableSettingsPreview review, {
  PortableSettingsApplyPermit? permit,
}) => controller.applyPortableUiSetting(
  field,
  review,
  permit ?? PortableSettingsApplyPermit(field, () => true),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final retire in [false, true]) {
    test(
      'queued preference samples the field permit after unrelated write (retired: $retire)',
      () async {
        final lab = await _setup();
        final c = lab.controller;
        final delay = lab.store.delayWrite = Completer<void>();
        final entered = lab.store.writeStarted = Completer<void>();
        final blocker = c.repository.setAutoRefreshPreference(
          AutoRefreshPreference.every30Seconds,
        );
        await entered.future;
        final review = _review(c);
        final permit = PortableSettingsApplyPermit(
          PortableSetting.theme,
          () => true,
        );
        final queued = _apply(c, PortableSetting.theme, review, permit: permit);
        expect(lab.store.writes.map((write) => write.key), [
          'flutter.ui_refresh_v1',
        ]);
        if (retire) permit.retire();
        delay.complete();
        await blocker;
        expect(
          await queued,
          retire
              ? PortableSettingsApplyOutcome.stale
              : PortableSettingsApplyOutcome.saved,
        );
        expect(lab.store.writes.map((write) => write.key), [
          'flutter.ui_refresh_v1',
          if (!retire) 'flutter.ui_theme_v1',
        ]);
        expect(lab.prefs.getString('ui_theme_v1'), retire ? 'light' : 'dark');
        expect(lab.store.reads, 1);
        expect(
          await _apply(c, PortableSetting.highContrast, review),
          PortableSettingsApplyOutcome.stale,
        );
      },
    );
  }

  test(
    'retiring the permit cannot cancel a write already handed to the platform',
    () async {
      final lab = await _setup();
      final c = lab.controller;
      final delay = lab.store.delayWrite = Completer<void>();
      final entered = lab.store.writeStarted = Completer<void>();
      final permit = PortableSettingsApplyPermit(
        PortableSetting.theme,
        () => true,
      );
      final saving = _apply(
        c,
        PortableSetting.theme,
        _review(c),
        permit: permit,
      );
      await entered.future;
      permit.retire();
      delay.complete();
      expect(await saving, PortableSettingsApplyOutcome.saved);
      expect(c.themePreference, AppThemePreference.dark);
      expect(lab.store.writes.length, 1);
      expect(lab.store.reads, 1);
    },
  );

  test(
    'old unused reviews remain stale after display ABA and after successful same-value reread',
    () async {
      final lab = await _setup();
      final c = lab.controller;
      final aba = _review(c);
      await c.setHighContrast(true);
      await c.setHighContrast(false);
      expect(c.displayPreferences, aba.current);
      expect(
        await _apply(c, PortableSetting.theme, aba),
        PortableSettingsApplyOutcome.stale,
      );
      final beforeUncertainty = _review(c);
      lab.store.rejectWrites = true;
      lab.store.failReadBack = true;
      expect(
        await _apply(c, PortableSetting.theme, _review(c)),
        PortableSettingsApplyOutcome.unconfirmed,
      );
      lab.store.failReadBack = false;
      expect(
        (await c.readPortableUiPreferences())?.preferences,
        beforeUncertainty.current,
      );
      expect(
        await _apply(c, PortableSetting.theme, beforeUncertainty),
        PortableSettingsApplyOutcome.stale,
      );
      expect(lab.store.writes.length, 3);
    },
  );

  test(
    'queued comparison rechecks the whole snapshot immediately before writing',
    () async {
      final lab = await _setup();
      final c = lab.controller;
      final delay = lab.store.delayWrite = Completer<void>();
      final entered = lab.store.writeStarted = Completer<void>();
      final blocker = c.repository.setAutoRefreshPreference(
        AutoRefreshPreference.every30Seconds,
      );
      await entered.future;
      final queued = _apply(c, PortableSetting.theme, _review(c));
      c.highContrast =
          true; // Simulate a changed observed setting during the hold.
      delay.complete();
      await blocker;
      expect(await queued, PortableSettingsApplyOutcome.stale);
      expect(lab.store.writes.map((write) => write.key), [
        'flutter.ui_refresh_v1',
      ]);
      expect(lab.store.reads, 1);
    },
  );

  test(
    'ordinary per-setting change still uses the normal local setter',
    () async {
      final lab = await _setup();
      final c = lab.controller;
      var updates = 0;
      c.addListener(() => updates++);
      await c.setHighContrast(true);
      expect(c.highContrast, isTrue);
      expect(c.displayPreferencesKnown, isTrue);
      expect(updates, 1);
      expect(lab.store.writes, [
        (key: 'flutter.ui_high_contrast_v1', value: true),
      ]);
      expect(lab.sideEffects, isEmpty);
    },
  );

  test(
    'applies exactly one changed allowlisted field after each fresh comparison',
    () async {
      final lab = await _setup();
      final c = lab.controller;
      final initial = _review(c);
      expect(
        await _apply(c, PortableSetting.theme, initial),
        PortableSettingsApplyOutcome.saved,
      );
      expect(c.themePreference, AppThemePreference.dark);
      expect(lab.store.writes, [(key: 'flutter.ui_theme_v1', value: 'dark')]);
      expect(
        await _apply(c, PortableSetting.reduceMotion, initial),
        PortableSettingsApplyOutcome.stale,
      );
      expect(lab.store.writes.length, 1);
      for (final (field, key, value) in [
        (PortableSetting.highContrast, 'flutter.ui_high_contrast_v1', true),
        (PortableSetting.reduceMotion, 'flutter.ui_reduce_motion_v1', true),
        (PortableSetting.showNodeMetrics, 'flutter.ui_node_metrics_v1', false),
      ]) {
        expect(
          await _apply(c, field, _review(c)),
          PortableSettingsApplyOutcome.saved,
        );
        expect(lab.store.writes.last, (key: key, value: value));
      }
      expect(c.displayPreferences, incoming);
      expect(lab.store.writes.length, 4);
      expect(lab.store.reads, 1);
      expect(lab.sideEffects, isEmpty);
      expect(
        await _apply(c, PortableSetting.theme, _review(c)),
        PortableSettingsApplyOutcome.stale,
      );
      expect(lab.store.writes.length, 4);
    },
  );

  test(
    'false platform write reconciles the optimistic cache without retrying',
    () async {
      final lab = await _setup();
      lab.store.rejectWrites = true;
      final c = lab.controller;
      expect(
        await _apply(c, PortableSetting.theme, _review(c)),
        PortableSettingsApplyOutcome.unconfirmed,
      );
      expect(lab.store.writes.length, 1);
      expect(lab.store.reads, 2);
      expect(lab.prefs.getString('ui_theme_v1'), 'light');
      expect(c.displayPreferencesKnown, isTrue);
      expect(c.themePreference, AppThemePreference.light);
    },
  );

  test(
    'a failed read-back marks current unknown and blocks writes until a fresh read',
    () async {
      final lab = await _setup();
      lab.store.rejectWrites = true;
      lab.store.failReadBack = true;
      final c = lab.controller;
      expect(
        await _apply(c, PortableSetting.theme, _review(c)),
        PortableSettingsApplyOutcome.unconfirmed,
      );
      expect(
        lab.prefs.getString('ui_theme_v1'),
        'dark',
        reason:
            'the plugin retains its optimistic value until successful reload',
      );
      expect(c.displayPreferencesKnown, isFalse);
      expect(
        c.themePreference,
        AppThemePreference.light,
        reason: 'the live value was never assigned from optimistic cache',
      );
      expect(
        await _apply(c, PortableSetting.highContrast, _review(c)),
        PortableSettingsApplyOutcome.stale,
      );
      expect(await c.readPortableUiPreferences(), isNull);
      expect(lab.store.writes.length, 1);
      lab.store.failReadBack = false;
      expect(
        (await c.readPortableUiPreferences())?.preferences.theme,
        AppThemePreference.light,
      );
      expect(c.displayPreferencesKnown, isTrue);
      expect(lab.prefs.getString('ui_theme_v1'), 'light');
      expect(
        lab.store.writes.length,
        1,
        reason: 'read-back does not repeat the write',
      );
    },
  );

  test(
    'thrown response after a persisted value is read back, not misreported as saved',
    () async {
      final lab = await _setup();
      lab.store.throwAfterWrite = true;
      final c = lab.controller;
      expect(
        await _apply(c, PortableSetting.theme, _review(c)),
        PortableSettingsApplyOutcome.unconfirmed,
      );
      expect(c.displayPreferencesKnown, isTrue);
      expect(
        c.themePreference,
        AppThemePreference.dark,
        reason: 'the new value was read from the store, not inferred',
      );
      expect(lab.store.writes.length, 1);
      expect(lab.store.reads, 2);
    },
  );

  test(
    'pending write rejects queued duplicate, second field, and old comparison',
    () async {
      final lab = await _setup();
      final delay = lab.store.delayWrite = Completer<void>();
      final entered = lab.store.writeStarted = Completer<void>();
      final c = lab.controller;
      final comparison = _review(c);
      final saving = _apply(c, PortableSetting.theme, comparison);
      await entered.future;
      expect(c.displayPreferencesBusy, isTrue);
      expect(
        await _apply(c, PortableSetting.theme, comparison),
        PortableSettingsApplyOutcome.busy,
      );
      expect(
        await _apply(c, PortableSetting.highContrast, comparison),
        PortableSettingsApplyOutcome.busy,
      );
      delay.complete();
      expect(await saving, PortableSettingsApplyOutcome.saved);
      expect(c.displayPreferencesBusy, isFalse);
      expect(
        await _apply(c, PortableSetting.highContrast, comparison),
        PortableSettingsApplyOutcome.stale,
      );
      expect(lab.store.writes.length, 1);
    },
  );
}
