import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/main.dart';
import 'package:virthelm/ui/theme.dart';

class _NoVault implements CredentialVault {
  int accesses = 0;
  @override
  Future<ApiCredentials?> retrieve(String id) async {
    accesses++;
    return null;
  }

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    accesses++;
  }

  @override
  Future<void> remove(String id) async {
    accesses++;
  }
}

class _DelayedPolicy implements AppLockPlatform {
  var policy = Completer<bool>();
  @override
  Future<bool> readAppLock() => policy.future;
  @override
  Future<void> commitPolicy(AppLockAction action) async =>
      fail('Unexpected policy change');
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      fail('Unexpected authentication');
}

double _ratio(Color fg, Color bg) {
  final a = fg.computeLuminance() + .05;
  final b = bg.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

void main() {
  for (final brightness in Brightness.values) {
    for (final highContrast in [false, true]) {
      test(
        '${brightness.name} contrast=$highContrast: rules, roles and focus',
        () {
          final t = virthelmTheme(brightness, highContrast: highContrast);
          final s = t.colorScheme;
          expect(
            s.surface,
            brightness == Brightness.dark
                ? const Color(0xff151619)
                : const Color(0xfffbf9f6),
          );
          expect(t.canvasColor, s.surface);
          final inputs = t.inputDecorationTheme;
          final card = t.cardTheme.shape! as RoundedRectangleBorder;
          expect(card.borderRadius, BorderRadius.circular(8));
          expect(t.cardTheme.elevation, 0);
          expect(t.dialogTheme.backgroundColor, t.cardTheme.color);
          expect(t.bottomSheetTheme.backgroundColor, t.cardTheme.color);
          expect(inputs.errorBorder!.borderSide.color, s.error);
          expect(
            inputs.focusedErrorBorder!.borderSide.width,
            greaterThan(inputs.errorBorder!.borderSide.width),
          );
          for (final fg in [
            s.primary,
            s.secondary,
            s.onSurface,
            s.onSurfaceVariant,
            s.error,
          ]) {
            expect(_ratio(fg, t.cardTheme.color!), greaterThanOrEqualTo(4.5));
          }
          for (final border in [
            inputs.enabledBorder!,
            inputs.focusedBorder!,
            inputs.errorBorder!,
          ]) {
            expect(
              _ratio(border.borderSide.color, inputs.fillColor!),
              greaterThanOrEqualTo(3),
            );
          }
          expect(_ratio(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5));
          expect(
            _ratio(s.onPrimaryContainer, s.primaryContainer),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            _ratio(s.onSecondaryContainer, s.secondaryContainer),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            _ratio(
              t.snackBarTheme.actionTextColor!,
              t.snackBarTheme.backgroundColor!,
            ),
            greaterThanOrEqualTo(4.5),
          );
          expect(t.textSelectionTheme.cursorColor, s.primary);
          final button = t.filledButtonTheme.style!;
          const disabled = {WidgetState.disabled};
          expect(
            _ratio(
              button.foregroundColor!.resolve(disabled)!,
              button.backgroundColor!.resolve(disabled)!,
            ),
            greaterThanOrEqualTo(4.5),
          );
          expect(button.foregroundColor!.resolve(disabled), isNot(s.primary));
          if (highContrast) expect(card.side.color, s.outline);
        },
      );
    }
  }

  for (final preference in [
    AppThemePreference.system,
    AppThemePreference.amoled,
  ]) {
    testWidgets(
      'actual app: gate, connection and help dialog in ${preference.name}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 800);
        final platform = tester.platformDispatcher;
        platform.textScaleFactorTestValue = 2;
        platform.platformBrightnessTestValue = Brightness.dark;
        platform.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(highContrast: true);
        addTearDown(() {
          tester.view.resetDevicePixelRatio();
          tester.view.resetPhysicalSize();
          platform.clearTextScaleFactorTestValue();
          platform.clearPlatformBrightnessTestValue();
          platform.clearAccessibilityFeaturesTestValue();
        });
        SharedPreferences.setMockInitialValues({});
        final vault = _NoVault();
        final repo = ProfileRepository(
          await SharedPreferences.getInstance(),
          vault,
        );
        await repo.setThemePreference(preference);
        final lock = _DelayedPolicy();
        await tester.pumpWidget(
          VirtHelmApp(repository: repo, appLockPlatform: lock),
        );
        ThemeData at(Finder finder) => Theme.of(tester.element(finder));
        Future<void> tapVisible(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder);
        }

        final gate = find.text('Checking app lock…');
        final gated = at(gate);
        expect(gated.scaffoldBackgroundColor, const Color(0xff151619));
        expect(gated.dividerColor, gated.colorScheme.outline);
        final gateChrome = tester
            .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
              find
                  .ancestor(
                    of: gate,
                    matching: find.byType(
                      AnnotatedRegion<SystemUiOverlayStyle>,
                    ),
                  )
                  .first,
            )
            .value;
        expect(gateChrome.statusBarIconBrightness, Brightness.light);
        expect(gateChrome.systemNavigationBarIconBrightness, Brightness.light);
        expect(
          find.byKey(const Key('connection-name'), skipOffstage: false),
          findsNothing,
        );
        lock.policy.completeError(
          const FormatException('synthetic policy read failure'),
        );
        await tester.pumpAndSettle();
        final retry = find.text('Try again');
        expect(
          at(retry).scaffoldBackgroundColor,
          gated.scaffoldBackgroundColor,
        );
        expect(
          find.byKey(const Key('connection-name'), skipOffstage: false),
          findsNothing,
        );
        lock.policy = Completer<bool>();
        await tapVisible(retry);
        lock.policy.complete(false);
        await tester.pumpAndSettle();

        final form = find.byKey(const Key('connection-name'));
        final target = preference == AppThemePreference.amoled
            ? Colors.black
            : const Color(0xff151619);
        expect(at(form).scaffoldBackgroundColor, target);
        expect(at(form).dividerColor, at(form).colorScheme.outline);
        final help = find.byKey(const Key('connection-vpn-guide'));
        await tapVisible(help);
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(at(dialog).scaffoldBackgroundColor, target);
        expect(at(dialog).dialogTheme.backgroundColor, const Color(0xff1b1d22));
        expect(tester.takeException(), isNull);
        platform.platformBrightnessTestValue = Brightness.light;
        await tester.pumpAndSettle();
        expect(
          at(dialog).scaffoldBackgroundColor,
          preference == AppThemePreference.amoled
              ? Colors.black
              : const Color(0xfffbf9f6),
        );
        await tapVisible(find.text('Close'));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(form, findsOneWidget);
        final openBrowse = find.byKey(const Key('open-pbs-browser'));
        await tapVisible(openBrowse);
        await tester.pumpAndSettle();
        final pbs = find.byKey(const Key('pbs-address'));
        expect(
          at(pbs).scaffoldBackgroundColor,
          preference == AppThemePreference.amoled
              ? Colors.black
              : const Color(0xfffbf9f6),
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(pbs, findsNothing);
        expect(vault.accesses, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
