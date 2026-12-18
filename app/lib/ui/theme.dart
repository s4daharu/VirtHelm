import 'package:flutter/material.dart';

// Flat paper/charcoal, warm copper for actions, cool slate for observation.
const _lightCanvas = Color(0xfffbf9f6);
const _darkCanvas = Color(0xff151619);
const _lightInk = Color(0xff25252b);
const _darkInk = Color(0xffeaeaf0);
const _lightAccent = Color(0xff8a401d);
const _darkAccent = Color(0xfff0ae82);

/// Semantic status colors shared by badges, meters and summary cards.
///
/// Status is always paired with text and an icon; these colors supplement the
/// label rather than carrying meaning on their own.
@immutable
class VirtHelmStatusColors extends ThemeExtension<VirtHelmStatusColors> {
  const VirtHelmStatusColors({
    required this.positive,
    required this.warning,
    required this.error,
    required this.neutral,
  });

  final Color positive;
  final Color warning;
  final Color error;
  final Color neutral;

  static VirtHelmStatusColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<VirtHelmStatusColors>() ??
        _statusColors(theme.colorScheme);
  }

  @override
  VirtHelmStatusColors copyWith({
    Color? positive,
    Color? warning,
    Color? error,
    Color? neutral,
  }) => VirtHelmStatusColors(
    positive: positive ?? this.positive,
    warning: warning ?? this.warning,
    error: error ?? this.error,
    neutral: neutral ?? this.neutral,
  );

  @override
  VirtHelmStatusColors lerp(
    covariant ThemeExtension<VirtHelmStatusColors>? other,
    double t,
  ) {
    if (other is! VirtHelmStatusColors) return this;
    return VirtHelmStatusColors(
      positive: Color.lerp(positive, other.positive, t) ?? positive,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      error: Color.lerp(error, other.error, t) ?? error,
      neutral: Color.lerp(neutral, other.neutral, t) ?? neutral,
    );
  }
}

VirtHelmStatusColors _statusColors(ColorScheme colors) => VirtHelmStatusColors(
  positive: colors.secondary,
  warning: colors.onPrimaryContainer,
  error: colors.error,
  neutral: colors.onSurfaceVariant,
);

ThemeData virthelmTheme(
  Brightness brightness, {
  bool amoled = false,
  bool highContrast = false,
}) {
  final dark = brightness == Brightness.dark;
  final surface = dark ? (amoled ? Colors.black : _darkCanvas) : _lightCanvas;
  final cardColor = dark ? const Color(0xff1b1d22) : Colors.white;
  final ink = dark ? _darkInk : _lightInk;
  final accent = dark ? _darkAccent : _lightAccent;
  final accentInk = dark ? _lightInk : Colors.white;
  final link = dark ? const Color(0xffb6c8db) : const Color(0xff3c5268);
  final attentionSurface = dark
      ? const Color(0xff332827)
      : const Color(0xfff1e3d9);
  final wash = dark ? const Color(0xff23252b) : const Color(0xfff1e8df);
  final muted = dark
      ? (highContrast ? const Color(0xffd3d3dc) : const Color(0xffb8b9c5))
      : (highContrast ? const Color(0xff46454e) : const Color(0xff5d5c64));
  final edge = dark
      ? (highContrast ? const Color(0xff979ba7) : const Color(0xff777b87))
      : (highContrast ? const Color(0xff655e5c) : const Color(0xff8a8280));
  final rule = highContrast
      ? edge
      : (dark ? const Color(0xff40424a) : const Color(0xffd5cbc3));
  // Material provides matching error, scrim and fixed roles; our UI roles
  // remain stable across Android versions and system accent colors.
  final scheme =
      ColorScheme.fromSeed(
        seedColor: _lightAccent,
        brightness: brightness,
        contrastLevel: highContrast ? .5 : 0,
      ).copyWith(
        primary: accent,
        onPrimary: accentInk,
        primaryContainer: attentionSurface,
        onPrimaryContainer: accent,
        secondary: link,
        onSecondary: accentInk,
        secondaryContainer: wash,
        onSecondaryContainer: link,
        tertiary: accent,
        onTertiary: accentInk,
        tertiaryContainer: attentionSurface,
        onTertiaryContainer: accent,
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: muted,
        surfaceContainerLowest: surface,
        surfaceContainerLow: cardColor,
        surfaceContainer: cardColor,
        surfaceContainerHigh: wash,
        surfaceContainerHighest: wash,
        surfaceBright: cardColor,
        surfaceDim: wash,
        outline: edge,
        outlineVariant: rule,
        inverseSurface: dark ? _lightCanvas : _darkCanvas,
        onInverseSurface: dark ? _lightInk : _darkInk,
        inversePrimary: dark ? _lightAccent : _darkAccent,
        surfaceTint: Colors.transparent,
      );
  final focus = accent.withValues(alpha: dark ? .26 : .17);
  final corner = BorderRadius.circular(8);
  final shape = RoundedRectangleBorder(borderRadius: corner);
  OutlineInputBorder field(Color color, {double width = 1}) =>
      OutlineInputBorder(
        borderRadius: corner,
        borderSide: BorderSide(color: color, width: width),
      );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final baseText = base.textTheme.apply(bodyColor: ink, displayColor: ink);
  final textTheme = baseText.copyWith(
    headlineSmall: baseText.headlineSmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.3,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
    headlineMedium: baseText.headlineMedium?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.4,
    ),
    titleLarge: baseText.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.1,
    ),
    titleMedium: baseText.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    bodyMedium: baseText.bodyMedium?.copyWith(height: 1.35),
    bodySmall: baseText.bodySmall?.copyWith(
      height: 1.35,
      color: scheme.onSurfaceVariant,
    ),
    labelSmall: baseText.labelSmall?.copyWith(
      letterSpacing: 0.5,
      fontWeight: FontWeight.w600,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: surface,
    textTheme: textTheme,
    extensions: <ThemeExtension<dynamic>>[_statusColors(scheme)],
    focusColor: focus,
    canvasColor: surface,
    cardColor: cardColor,
    primaryColor: accent,
    dividerColor: rule,
    disabledColor: muted,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: accent.withValues(alpha: dark ? .30 : .20),
      selectionHandleColor: accent,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      foregroundColor: ink,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cardColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: corner,
        side: BorderSide(color: rule),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: field(edge),
      enabledBorder: field(edge),
      disabledBorder: field(rule),
      focusedBorder: field(accent, width: 2),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, width: 2),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    chipTheme: ChipThemeData(
      side: BorderSide(color: edge),
      shape: shape,
      backgroundColor: cardColor,
      selectedColor: scheme.primaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      labelStyle: textTheme.labelLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        disabledBackgroundColor: wash,
        minimumSize: const Size(64, 48),
        disabledForegroundColor: muted,
        shape: shape,
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style:
          OutlinedButton.styleFrom(
            minimumSize: const Size(64, 48),
            disabledForegroundColor: muted,
            shape: shape,
            textStyle: textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ).copyWith(
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return BorderSide(color: rule);
              }
              if (states.contains(WidgetState.focused)) {
                return BorderSide(color: accent, width: 2);
              }
              return BorderSide(color: edge);
            }),
          ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        disabledForegroundColor: muted,
        shape: shape,
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurfaceVariant,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      minVerticalPadding: 12,
    ),
    navigationBarTheme: NavigationBarThemeData(
      indicatorColor: scheme.primaryContainer,
      indicatorShape: shape,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
      height: 72,
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return textTheme.labelSmall?.copyWith(
          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          color: selected ? accent : muted,
        );
      }),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: rule,
      indicatorColor: scheme.primary,
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      labelStyle: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      unselectedLabelStyle: textTheme.titleSmall,
      indicatorSize: TabBarIndicatorSize.label,
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: cardColor,
      elevation: 0,
      shape: shape.copyWith(side: BorderSide(color: rule)),
    ),
    dialogTheme: DialogThemeData(
      elevation: 0,
      backgroundColor: cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: corner,
        side: BorderSide(color: rule),
      ),
    ),
    dividerTheme: DividerThemeData(color: rule, thickness: 1, space: 24),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      actionTextColor: scheme.inversePrimary,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
      shape: shape,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 0,
      shape: shape,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(cardColor),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(shape),
        side: WidgetStatePropertyAll(BorderSide(color: rule)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      elevation: 0,
      color: cardColor,
      surfaceTintColor: Colors.transparent,
      shape: shape.copyWith(side: BorderSide(color: rule)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      elevation: 0,
      modalElevation: 0,
      backgroundColor: cardColor,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: textTheme.bodySmall?.copyWith(color: scheme.onInverseSurface),
    ),
  );
}

enum _StatusTone { positive, warning, error, neutral }

_StatusTone _statusTone(String value) {
  final normalized = value.trim().toLowerCase();
  const positive = {
    'running',
    'online',
    'active',
    'enabled',
    'succeeded',
    'success',
    'ok',
    'healthy',
    'done',
  };
  const warning = {
    'stopped',
    'offline',
    'inactive',
    'paused',
    'pending',
    'warning',
    'degraded',
    'starting',
    'stopping',
  };
  const error = {'failed', 'error', 'disabled', 'unavailable', 'critical'};
  if (positive.contains(normalized)) return _StatusTone.positive;
  if (warning.contains(normalized)) return _StatusTone.warning;
  if (error.contains(normalized)) return _StatusTone.error;
  return _StatusTone.neutral;
}

/// Compact status badge with text, an icon and a semantic color.
///
/// The label is never replaced by color alone, so status remains readable with
/// color-vision deficiencies, in high-contrast mode and through TalkBack.
class StatusChip extends StatelessWidget {
  const StatusChip({
    super.key,
    required this.status,
    this.lastObserved = false,
    this.icon,
  });

  final String status;
  final bool lastObserved;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = VirtHelmStatusColors.of(context);
    final tone = lastObserved ? _StatusTone.neutral : _statusTone(status);
    final color = switch (tone) {
      _StatusTone.positive => colors.positive,
      _StatusTone.warning => colors.warning,
      _StatusTone.error => colors.error,
      _StatusTone.neutral => colors.neutral,
    };
    final resolvedIcon = lastObserved
        ? Icons.history_rounded
        : icon ??
              switch (tone) {
                _StatusTone.positive => Icons.check_circle_rounded,
                _StatusTone.warning => Icons.warning_amber_rounded,
                _StatusTone.error => Icons.error_rounded,
                _StatusTone.neutral => Icons.help_outline_rounded,
              };
    return Semantics(
      label: lastObserved ? 'Last observed status: $status' : 'Status: $status',
      container: true,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            color: color.withValues(alpha: 0.13),
            border: Border.all(color: color.withValues(alpha: 0.22)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(resolvedIcon, size: 14, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.primaryContainer.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  icon,
                  size: 36,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                body,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              if (action != null) ...[const SizedBox(height: 18), action!],
            ],
          ),
        ),
      ),
    ),
  );
}
