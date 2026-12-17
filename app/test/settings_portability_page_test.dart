import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/profile_portability.dart';
import 'package:virthelm/ui/settings_portability_page.dart';

const current = (
  theme: AppThemePreference.system,
  highContrast: false,
  reduceMotion: false,
  showNodeMetrics: true,
);
const proposed = (
  theme: AppThemePreference.dark,
  highContrast: true,
  reduceMotion: false,
  showNodeMetrics: false,
);
const inputKey = Key('settings-portability-input');
const previewKey = Key('settings-portability-preview');

Widget fixture(
  PortableUiPreferences settings, {
  Future<PortableSettingsApplyOutcome> Function(
    PortableSetting,
    PortableSettingsPreview,
    PortableSettingsApplyPermit,
  )?
  apply,
  Future<PortableSettingsObservation?> Function()? readCurrent,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)),
    child: child!,
  ),
  home: SettingsPortabilityPage(
    current: settings,
    onApply: apply,
    readCurrent: readCurrent,
  ),
);

Future<void> preview(WidgetTester tester, String source) async {
  final input = find.byKey(inputKey);
  await tester.ensureVisible(input);
  await tester.enterText(input, source);
  await tester.pumpAndSettle();
  final button = find.byKey(previewKey);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> see(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
}

void main() {
  testWidgets(
    'input changed during a delayed local read does not publish an old comparison',
    (tester) async {
      final loading = Completer<PortableSettingsObservation?>();
      await tester.pumpWidget(
        fixture(current, readCurrent: () => loading.future),
      );
      await preview(tester, exportPortableSettings(proposed));
      final editor = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(inputKey),
          matching: find.byType(EditableText),
        ),
      );
      editor.controller.text = exportPortableSettings(current);
      loading.complete((preferences: current, revision: 0));
      await tester.pumpAndSettle();
      expect(find.text('Pasted input changed. Preview again.'), findsOneWidget);
      expect(find.text('Proposed: Dark'), findsNothing);
    },
  );

  testWidgets(
    'old buttons are stale and one pending Apply cannot be duplicated',
    (tester) async {
      final saving = Completer<PortableSettingsApplyOutcome>();
      final actions = <PortableSetting>[];
      Future<PortableSettingsApplyOutcome> apply(
        PortableSetting field,
        PortableSettingsPreview review,
        PortableSettingsApplyPermit permit,
      ) {
        actions.add(field);
        return saving.future;
      }

      await tester.pumpWidget(fixture(current, apply: apply));
      await preview(tester, exportPortableSettings(proposed));
      final button = find.byKey(
        const ValueKey('settings-portability-apply-theme'),
      );
      final stale = tester.widget<OutlinedButton>(button).onPressed!;
      unawaited(
        showDialog<void>(
          context: tester.element(button),
          builder: (_) => const AlertDialog(title: Text('Another route')),
        ),
      );
      await tester.pumpAndSettle();
      stale();
      expect(
        actions,
        isEmpty,
        reason: 'the comparison is covered by another route',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      const revised = (
        theme: AppThemePreference.light,
        highContrast: false,
        reduceMotion: false,
        showNodeMetrics: true,
      );
      await tester.pumpWidget(fixture(revised, apply: apply));
      await tester.pumpAndSettle();
      stale();
      expect(actions, isEmpty);
      await preview(tester, exportPortableSettings(proposed));
      final fresh = tester.widget<OutlinedButton>(button).onPressed!;
      fresh();
      fresh();
      await tester.pumpAndSettle();
      expect(actions, [PortableSetting.theme]);
      expect(find.text('Saving Theme…'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-portability-apply-highContrast')),
        findsNothing,
      );
      saving.complete(PortableSettingsApplyOutcome.unconfirmed);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Could not confirm saving Theme. Preview again before trying another change.',
        ),
        findsOneWidget,
      );
      expect(button, findsNothing);
    },
  );

  testWidgets(
    'previews bounded appearance diffs only, then invalidates stale results at 320dp 200%',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(fixture(current));
      await preview(tester, exportPortableSettings(proposed));
      await see(tester, find.text('Current: Device theme'));
      await see(tester, find.text('Proposed: Dark'));
      expect(find.text('Apply'), findsNothing);
      await tester.pumpWidget(fixture(proposed));
      await tester.pumpAndSettle();
      expect(find.text('Proposed: Dark'), findsNothing);
      await see(tester, find.text('Current settings changed. Preview again.'));
      await preview(tester, exportPortableSettings(proposed));
      await see(tester, find.text('No differences from current settings.'));
      final input = find.byKey(inputKey);
      await tester.ensureVisible(input);
      await tester.enterText(input, '{');
      await tester.pumpAndSettle();
      expect(find.text('No differences from current settings.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'export excludes unrelated data and invalid or oversized paste gives only fixed messaging',
    (tester) async {
      await tester.pumpWidget(fixture(current));
      await tester.tap(find.text('Export appearance settings'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        exportPortableSettings(current),
      );
      await preview(tester, '{"token":"raw-example"}');
      await see(
        tester,
        find.text('This is not a valid appearance settings export.'),
      );
      final input = find.byKey(inputKey);
      EditableText editor() => tester.widget<EditableText>(
        find.descendant(of: input, matching: find.byType(EditableText)),
      );
      expect(editor().controller.text, isEmpty);
      expect(find.textContaining('raw-example'), findsNothing);
      await tester.ensureVisible(input);
      await tester.enterText(input, 'a' * (portableSettingsMaxBytes + 1));
      await tester.pumpAndSettle();
      await see(tester, find.text('The export exceeds the 2 KiB limit.'));
      expect(editor().controller.text, isEmpty);
      expect(editor().enableIMEPersonalizedLearning, isFalse);
    },
  );
}
