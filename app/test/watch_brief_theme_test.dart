import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/ui/theme.dart';
import 'package:virthelm/ui/watch_brief_theme.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05;
  final y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Watch Brief is global and readable in ${brightness.name}', (
      tester,
    ) async {
      final theme = virthelmTheme(brightness);
      const inside = Key('pilot');
      const outside = Key('original');
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Column(
            children: [
              SizedBox(key: outside),
              WatchBriefTheme(child: SizedBox(key: inside)),
            ],
          ),
        ),
      );
      final context = tester.element(find.byKey(inside));
      final p = WatchBriefPalette.of(context);
      final local = Theme.of(context);
      final original = Theme.of(tester.element(find.byKey(outside)));
      expect(original.scaffoldBackgroundColor, theme.scaffoldBackgroundColor);
      expect(original.colorScheme, theme.colorScheme);
      expect(local.scaffoldBackgroundColor, p.canvas);
      expect(local.colorScheme.primary, p.accent);
      expect(local.colorScheme.onPrimary, p.onAccent);
      expect(local.colorScheme.onSurface, p.ink);
      expect(local.colorScheme.onSurfaceVariant, p.muted);
      expect(local.colorScheme.error, original.colorScheme.error);
      expect(
        local.colorScheme.errorContainer,
        original.colorScheme.errorContainer,
      );
      expect(local.colorScheme.onError, original.colorScheme.onError);
      expect(
        local.colorScheme.onErrorContainer,
        original.colorScheme.onErrorContainer,
      );
      expect(
        local.textTheme.titleLarge?.fontSize,
        original.textTheme.titleLarge?.fontSize,
      );
      expect(
        local.textTheme.titleLarge?.fontWeight,
        original.textTheme.titleLarge?.fontWeight,
      );
      expect(local.filledButtonTheme, original.filledButtonTheme);
      expect(local.materialTapTargetSize, original.materialTapTargetSize);
      final dark = brightness == Brightness.dark;
      expect(p.canvas, Color(dark ? 0xff151619 : 0xfffbf9f6));
      expect(p.surface, Color(dark ? 0xff1b1d22 : 0xffffffff));
      expect(p.attention, Color(dark ? 0xfff0ae82 : 0xff8a401d));
      expect(p.link, Color(dark ? 0xffb6c8db : 0xff3c5268));
      for (final bg in [p.canvas, p.surface, p.attentionSurface]) {
        for (final fg in [p.ink, p.muted, p.attention, p.link]) {
          expect(contrast(fg, bg), greaterThanOrEqualTo(4.5));
        }
      }
      expect(contrast(p.onAccent, p.accent), greaterThanOrEqualTo(4.5));
      expect(
        contrast(local.colorScheme.outline, p.surface),
        greaterThanOrEqualTo(3),
      );
      expect(
        local.navigationBarTheme.iconTheme?.resolve({
          WidgetState.selected,
        })?.color,
        p.accent,
      );
      expect(local.navigationBarTheme.iconTheme?.resolve({})?.color, p.muted);
      expect(local.appBarTheme.backgroundColor, p.canvas);
      expect(local.cardTheme.color, p.surface);
      expect(
        local.inputDecorationTheme.focusedBorder?.borderSide.color,
        p.accent,
      );
      expect(
        contrast(
          local.inputDecorationTheme.enabledBorder!.borderSide.color,
          p.surface,
        ),
        greaterThanOrEqualTo(3),
      );
      final status = local.extension<VirtHelmStatusColors>()!;
      expect(status.positive, p.link);
      expect(status.warning, p.attention);
      expect(status.error, theme.colorScheme.error);
      expect(original.extension<VirtHelmStatusColors>()!.positive, p.link);
    });
  }

  testWidgets(
    'nested wrappers preserve inherited overrides and shell identity',
    (tester) async {
      final enabled = ValueNotifier(true);
      addTearDown(enabled.dispose);
      const inside = Key('shell');
      const outside = Key('ordinary');
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark).copyWith(
            focusColor: const Color(0xff8090aa),
            cardTheme: const CardThemeData(margin: EdgeInsets.all(3)),
          ),
          home: Column(
            children: [
              const SizedBox(key: outside),
              ValueListenableBuilder<bool>(
                valueListenable: enabled,
                child: const SizedBox(key: inside),
                builder: (context, on, child) =>
                    WatchBriefTheme(enabled: on, child: child!),
              ),
            ],
          ),
        ),
      );
      final shell = tester.element(find.byKey(inside));
      final original = Theme.of(tester.element(find.byKey(outside)));
      expect(Theme.of(shell), original);
      expect(Theme.of(shell).focusColor, const Color(0xff8090aa));
      enabled.value = false;
      await tester.pump();
      expect(tester.element(find.byKey(inside)), same(shell));
      expect(Theme.of(shell), original);
      enabled.value = true;
      await tester.pump();
      expect(tester.element(find.byKey(inside)), same(shell));
      expect(Theme.of(shell), original);
    },
  );

  testWidgets('AMOLED and stronger app contrast remain distinct preferences', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: virthelmTheme(Brightness.dark, amoled: true, highContrast: true),
        home: const WatchBriefTheme(child: SizedBox(key: Key('amoled'))),
      ),
    );
    final context = tester.element(find.byKey(const Key('amoled')));
    final p = WatchBriefPalette.of(context);
    expect(p.canvas, Colors.black);
    expect(Theme.of(context).scaffoldBackgroundColor, Colors.black);
    expect(contrast(p.line, p.surface), greaterThanOrEqualTo(3));
  });
}
