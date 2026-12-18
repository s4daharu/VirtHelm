import 'package:flutter/material.dart';

/// Editorial names for the Material roles shared by every VirtHelm navigator.
/// Reading the inherited values also respects local overrides and animated
/// transitions; the palette never generates a second theme.
@immutable
class WatchBriefPalette {
  const WatchBriefPalette._(this._theme);
  final ThemeData _theme;
  ColorScheme get _colors => _theme.colorScheme;

  static WatchBriefPalette of(BuildContext context) =>
      WatchBriefPalette._(Theme.of(context));

  Color get canvas => _theme.scaffoldBackgroundColor;
  Color get surface => _colors.surfaceContainerLow;
  Color get ink => _colors.onSurface;
  Color get muted => _colors.onSurfaceVariant;
  Color get line => _colors.outlineVariant;
  Color get accent => _colors.primary;
  Color get onAccent => _colors.onPrimary;
  Color get attention => _colors.onPrimaryContainer;
  Color get attentionSurface => _colors.primaryContainer;
  Color get link => _colors.secondary;
}

/// Compatibility for the initial pilot call sites. The MaterialApp now owns
/// the theme. Neither value of [enabled] introduces an inherited Theme or
/// changes the element path, so changing tabs preserves nested route state.
class WatchBriefTheme extends StatelessWidget {
  const WatchBriefTheme({super.key, this.enabled = true, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
