import 'dart:convert';

import 'app_preferences.dart';

/// The entire export allowlist. This deliberately cannot take a profile,
/// repository, connection, credentials, or notification settings.
typedef PortableUiPreferences = ({
  AppThemePreference theme,
  bool highContrast,
  bool reduceMotion,
  bool showNodeMetrics,
});

const portableSettingsMaxBytes = 2048;
const _format = 'virthelm-ui-settings';
const _version = 1;
const _envelopeKeys = {'format', 'version', 'preferences'};
const _preferenceKeys = {
  'theme',
  'highContrast',
  'reduceMotion',
  'showNodeMetrics',
};

enum PortableSetting {
  theme,
  highContrast,
  reduceMotion,
  showNodeMetrics;

  Object valueIn(PortableUiPreferences preferences) => switch (this) {
    theme => preferences.theme,
    highContrast => preferences.highContrast,
    reduceMotion => preferences.reduceMotion,
    showNodeMetrics => preferences.showNodeMetrics,
  };
}

/// A live local observation. Its revision is never serialized in the export.
typedef PortableSettingsObservation = ({
  PortableUiPreferences preferences,
  int revision,
});

/// One user action for one allowlisted field. Its page can retire it before
/// the serial write begins, even if the page is later visible again.
final class PortableSettingsApplyPermit {
  PortableSettingsApplyPermit(this.field, bool Function() isCurrent)
    : _isCurrent = isCurrent;

  final PortableSetting field;
  bool Function()? _isCurrent;

  bool allows(PortableSetting requested) {
    try {
      return requested == field && (_isCurrent?.call() ?? false);
    } catch (_) {
      return false;
    }
  }

  bool consume(PortableSetting requested) {
    final allowed = allows(requested);
    retire();
    return allowed;
  }

  void retire() => _isCurrent = null;
}

enum PortableSettingsApplyOutcome { saved, stale, busy, unconfirmed }

sealed class PortableSettingsResult {
  const PortableSettingsResult();
}

/// Fixed issues only. Never expose input, decoder exceptions or raw field names.
enum PortableSettingsIssue implements PortableSettingsResult {
  tooLarge,
  invalidDocument,
  unsupportedVersion,
}

/// In-memory comparison, never an instruction to change settings.
final class PortableSettingsPreview extends PortableSettingsResult {
  const PortableSettingsPreview._(
    this.current,
    this.proposed,
    this.observationRevision,
  );

  final PortableUiPreferences current;
  final PortableUiPreferences proposed;
  final int? observationRevision;

  Iterable<PortableSetting> get changedFields => PortableSetting.values.where(
    (field) => field.valueIn(current) != field.valueIn(proposed),
  );

  bool isBasedOn(PortableUiPreferences settings) => settings == current;
}

String _wireTheme(AppThemePreference theme) => switch (theme) {
  AppThemePreference.system => 'system',
  AppThemePreference.light => 'light',
  AppThemePreference.dark => 'dark',
  AppThemePreference.amoled => 'amoled',
};

AppThemePreference? _parseTheme(Object? value) {
  for (final theme in AppThemePreference.values) {
    if (value == _wireTheme(theme)) return theme;
  }
  return null;
}

String exportPortableSettings(PortableUiPreferences settings) =>
    const JsonEncoder.withIndent('  ').convert({
      'format': _format,
      'version': _version,
      'preferences': {
        'theme': _wireTheme(settings.theme),
        'highContrast': settings.highContrast,
        'reduceMotion': settings.reduceMotion,
        'showNodeMetrics': settings.showNodeMetrics,
      },
    });

bool portableSettingsFits(String source) =>
    source.length <= portableSettingsMaxBytes &&
    utf8.encode(source).length <= portableSettingsMaxBytes;

PortableSettingsResult previewPortableSettings(
  String source, {
  required PortableUiPreferences current,
  int? observationRevision,
}) {
  if (!portableSettingsFits(source)) return PortableSettingsIssue.tooLarge;
  try {
    // jsonDecode otherwise accepts duplicate JSON names (last value wins).
    if (!_hasUniqueShallowKeys(source)) {
      return PortableSettingsIssue.invalidDocument;
    }
    final envelope = _exactObject(jsonDecode(source), _envelopeKeys);
    if (envelope == null ||
        envelope['format'] != _format ||
        envelope['version'] is! int) {
      return PortableSettingsIssue.invalidDocument;
    }
    if (envelope['version'] != _version) {
      return PortableSettingsIssue.unsupportedVersion;
    }
    final preferences = _exactObject(envelope['preferences'], _preferenceKeys);
    if (preferences == null) return PortableSettingsIssue.invalidDocument;
    final theme = _parseTheme(preferences['theme']);
    final highContrast = preferences['highContrast'];
    final reduceMotion = preferences['reduceMotion'];
    final showNodeMetrics = preferences['showNodeMetrics'];
    if (theme == null ||
        highContrast is! bool ||
        reduceMotion is! bool ||
        showNodeMetrics is! bool) {
      return PortableSettingsIssue.invalidDocument;
    }
    return PortableSettingsPreview._(current, (
      theme: theme,
      highContrast: highContrast,
      reduceMotion: reduceMotion,
      showNodeMetrics: showNodeMetrics,
    ), observationRevision);
  } on FormatException {
    return PortableSettingsIssue.invalidDocument;
  }
}

Map<String, Object?>? _exactObject(Object? value, Set<String> keys) =>
    value is Map<String, Object?> &&
        value.length == keys.length &&
        value.keys.every(keys.contains)
    ? value
    : null;

bool _isJsonWhitespace(int char) =>
    char == 32 || char == 9 || char == 10 || char == 13;

// Only two object levels and no arrays are valid in this format. Names are
// distinct across those two levels. Walk strings (including escaped quotes)
// without treating embedded punctuation as tokens; decode only candidate keys
// to catch escaped aliases. jsonDecode still validates the full syntax.
bool _hasUniqueShallowKeys(String source) {
  final keys = <String>{};
  var depth = 0;
  int at(int offset) => source.codeUnitAt(offset);
  for (var i = 0; i < source.length; i++) {
    switch (at(i)) {
      case 91 || 93: // [ or ]
        return false;
      case 123: // {
        if (++depth > 2) return false;
      case 125: // }
        if (--depth < 0) return false;
      case 34: // "
        final start = i++;
        while (i < source.length && at(i) != 34) {
          i += at(i) == 92 ? 2 : 1;
        }
        if (i >= source.length) return false;
        var next = i + 1;
        while (next < source.length && _isJsonWhitespace(at(next))) {
          next++;
        }
        if (next < source.length &&
            at(next) == 58 &&
            !keys.add(jsonDecode(source.substring(start, i + 1)) as String)) {
          return false;
        }
    }
  }
  return depth == 0;
}
