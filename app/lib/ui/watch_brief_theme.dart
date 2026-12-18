import 'package:flutter/material.dart';

import 'theme.dart';

/// Colors from the Watch Brief boards. A quiet separator is decorative; use
/// the Material outline color for controls whose boundary needs to be visible.
@immutable
class WatchBriefPalette {
  const WatchBriefPalette._(this._dark, this._amoled, this._strongRules);

  final bool _dark;
  final bool _amoled;
  final bool _strongRules;

  static WatchBriefPalette of(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    // VirtHelm's in-app contrast preference, unlike the OS preference, is
    // represented in the parent theme by full-strength outline dividers.
    final strongRules =
        (MediaQuery.maybeHighContrastOf(context) ?? false) ||
        theme.dividerTheme.color == theme.colorScheme.outline;
    return WatchBriefPalette._(
      dark,
      dark && theme.scaffoldBackgroundColor == Colors.black,
      strongRules,
    );
  }

  Color get canvas => _amoled
      ? Colors.black
      : (_dark ? const Color(0xff151619) : const Color(0xfffbf9f6));
  Color get surface => _dark ? const Color(0xff1b1d22) : Colors.white;
  Color get ink => _dark ? const Color(0xffeaeaf0) : const Color(0xff25252b);
  Color get muted => _dark ? const Color(0xffb8b9c5) : const Color(0xff5d5c64);
  Color get line => _strongRules
      ? _edge
      : (_dark ? const Color(0xff40424a) : const Color(0xffd5cbc3));
  Color get accent => _dark ? const Color(0xfff0ae82) : const Color(0xff8a401d);
  Color get onAccent => _dark ? const Color(0xff25252b) : Colors.white;
  Color get attention => accent;
  Color get attentionSurface =>
      _dark ? const Color(0xff332827) : const Color(0xfff1e3d9);
  Color get link => _dark ? const Color(0xffb6c8db) : const Color(0xff3c5268);
  Color get _edge => _dark ? const Color(0xff777b87) : const Color(0xff8a8280);
  Color get _wash => _dark ? const Color(0xff23252b) : const Color(0xfff1e8df);
}

/// Opt-in styling for pilot surfaces; never install this on the app navigator.
class WatchBriefTheme extends StatelessWidget {
  const WatchBriefTheme({super.key, this.enabled = true, required this.child});

  final bool enabled;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    // Keep the same Theme → child element path when switching shell tabs.
    if (!enabled) return Theme(data: base, child: child);
    final p = WatchBriefPalette.of(context);
    final colors = base.colorScheme.copyWith(
      primary: p.accent,
      onPrimary: p.onAccent,
      primaryContainer: p.attentionSurface,
      onPrimaryContainer: p.attention,
      secondary: p.link,
      onSecondary: p.onAccent,
      secondaryContainer: p._wash,
      onSecondaryContainer: p.link,
      tertiary: p.attention,
      onTertiary: p.onAccent,
      tertiaryContainer: p.attentionSurface,
      onTertiaryContainer: p.attention,
      surface: p.canvas,
      onSurface: p.ink,
      onSurfaceVariant: p.muted,
      surfaceContainerLowest: p.canvas,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p._wash,
      surfaceContainerHighest: p._wash,
      surfaceBright: p.surface,
      surfaceDim: p._wash,
      surfaceTint: Colors.transparent,
      outline: p._edge,
      outlineVariant: p.line,
    );
    final text = base.textTheme
        .apply(displayColor: p.ink, bodyColor: p.ink)
        .copyWith(
          bodySmall: base.textTheme.bodySmall?.copyWith(color: p.muted),
        );
    final inputs = base.inputDecorationTheme;
    InputBorder? border(InputBorder? b, Color color) =>
        b?.copyWith(borderSide: b.borderSide.copyWith(color: color));
    ShapeBorder? withRule(ShapeBorder? shape) => shape is OutlinedBorder
        ? shape.copyWith(side: shape.side.copyWith(color: p.line))
        : shape;
    final nav = base.navigationBarTheme;
    final chip = base.chipTheme;
    final data = base.copyWith(
      colorScheme: colors,
      textTheme: text,
      scaffoldBackgroundColor: p.canvas,
      canvasColor: p.canvas,
      cardColor: p.surface,
      primaryColor: p.accent,
      dividerColor: p.line,
      focusColor: p.accent.withValues(alpha: base.focusColor.a),
      extensions: [
        for (final e in base.extensions.values)
          if (e is! VirtHelmStatusColors) e,
        VirtHelmStatusColors(
          positive: p.link,
          warning: p.attention,
          error: colors.error,
          neutral: p.muted,
        ),
      ],
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: p.canvas,
        foregroundColor: p.ink,
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(color: p.ink),
      ),
      cardTheme: base.cardTheme.copyWith(
        color: p.surface,
        shape: withRule(base.cardTheme.shape),
      ),
      dividerTheme: base.dividerTheme.copyWith(color: p.line),
      inputDecorationTheme: inputs.copyWith(
        fillColor: p.surface,
        enabledBorder: border(inputs.enabledBorder, p._edge),
        focusedBorder: border(inputs.focusedBorder, p.accent),
      ),
      listTileTheme: base.listTileTheme.copyWith(iconColor: p.muted),
      chipTheme: chip.copyWith(
        backgroundColor: p.surface,
        selectedColor: p.attentionSurface,
        side: BorderSide(color: p._edge),
        labelStyle: chip.labelStyle?.copyWith(color: p.ink),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: base.outlinedButtonTheme.style?.copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? null
                : BorderSide(color: p._edge),
          ),
        ),
      ),
      tabBarTheme: base.tabBarTheme.copyWith(
        dividerColor: p.line,
        indicatorColor: p.accent,
        labelColor: p.accent,
        unselectedLabelColor: p.muted,
      ),
      navigationBarTheme: nav.copyWith(
        backgroundColor: p.canvas,
        indicatorColor: p.attentionSurface,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final original = nav.iconTheme?.resolve(states);
          if (states.contains(WidgetState.disabled)) return original;
          return (original ?? const IconThemeData()).copyWith(
            color: states.contains(WidgetState.selected) ? p.accent : p.muted,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => nav.labelTextStyle
              ?.resolve(states)
              ?.copyWith(
                color: states.contains(WidgetState.selected)
                    ? p.accent
                    : p.muted,
              ),
        ),
      ),
      dialogTheme: base.dialogTheme.copyWith(
        backgroundColor: p.surface,
        shape: withRule(base.dialogTheme.shape),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: p.surface,
      ),
      progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
        color: p.accent,
        linearTrackColor: p._wash,
      ),
    );
    return Theme(data: data, child: child);
  }
}
