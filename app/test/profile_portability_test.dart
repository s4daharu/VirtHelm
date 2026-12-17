import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/profile_portability.dart';

const current = (
  theme: AppThemePreference.system,
  highContrast: false,
  reduceMotion: false,
  showNodeMetrics: true,
);
const changed = (
  theme: AppThemePreference.amoled,
  highContrast: true,
  reduceMotion: false,
  showNodeMetrics: false,
);

const sample =
    '{"format":"virthelm-ui-settings","version":1,'
    '"preferences":{"theme":"amoled","highContrast":true,'
    '"reduceMotion":false,"showNodeMetrics":false}}';

void main() {
  test('canonical version 1 export and current-to-proposed round trip', () {
    expect(jsonEncode(jsonDecode(exportPortableSettings(changed))), sample);
    final result = previewPortableSettings('  \n$sample\t ', current: current);
    expect(result, isA<PortableSettingsPreview>());
    final preview = result as PortableSettingsPreview;
    expect(preview.current, current);
    expect(preview.proposed, changed);
    expect(preview.changedFields, [
      PortableSetting.theme,
      PortableSetting.highContrast,
      PortableSetting.showNodeMetrics,
    ]);
    expect(preview.isBasedOn(current), isTrue);
    expect(preview.isBasedOn(changed), isFalse);
    expect(
      (previewPortableSettings(sample, current: changed)
              as PortableSettingsPreview)
          .changedFields,
      isEmpty,
    );
    for (final theme in AppThemePreference.values) {
      final snapshot = (
        theme: theme,
        highContrast: current.highContrast,
        reduceMotion: current.reduceMotion,
        showNodeMetrics: current.showNodeMetrics,
      );
      expect(
        (previewPortableSettings(
                  exportPortableSettings(snapshot),
                  current: current,
                )
                as PortableSettingsPreview)
            .proposed,
        snapshot,
      );
    }
  });

  test('different integer version has a fixed unsupported-version result', () {
    expect(
      previewPortableSettings(
        sample.replaceFirst(':1,', ':2,'),
        current: current,
      ),
      PortableSettingsIssue.unsupportedVersion,
    );
  });

  test(
    'fails whole preview for partial, differently typed or unexpected data',
    () {
      for (final rejected in [
        '',
        'null',
        '[]',
        '{}',
        sample.substring(0, sample.length - 1),
        '$sample$sample',
        sample.replaceFirst('"version":1,', ''),
        sample.replaceFirst(':1,', ':1.0,'),
        sample.replaceFirst(':1,', ':"1",'),
        sample.replaceFirst(':1,', ':true,'),
        sample.replaceFirst(':1,', ':null,'),
        sample.replaceFirst('virthelm-ui-settings', 'different-format'),
        sample.replaceFirst('"theme":"amoled",', ''),
        sample.replaceFirst('amoled', 'AMOLED'),
        sample.replaceFirst('amoled', 'external-token'),
        sample.replaceFirst('"theme"', '"Theme"'),
        sample.replaceFirst('true', '1'),
        sample.replaceFirst('true', '"true"'),
        sample.replaceFirst('true', 'null'),
        sample.replaceFirst('true', '{"token":"fake-user-token"}'),
        sample.replaceFirst(
          '"version":1,',
          '"origin":"https://pbs.invalid","version":1,',
        ),
        sample.replaceFirst(
          '"theme":',
          '"autoRefresh":"every30Seconds","theme":',
        ),
        sample.replaceFirst('"theme":', '"notificationAlerts":true,"theme":'),
        sample.replaceFirst('"theme":', '"allowInsecureTls":true,"theme":'),
        sample.replaceFirst(
          '"theme":',
          '"certificate":"test-fixture","theme":',
        ),
        sample.replaceFirst('"theme":', '"profileName":"work","theme":'),
        sample.replaceFirst('"theme":', '"backupData":[],"theme":'),
      ]) {
        expect(
          previewPortableSettings(rejected, current: current),
          PortableSettingsIssue.invalidDocument,
          reason: rejected,
        );
      }
    },
  );

  test(
    'duplicate keys including escaped aliases are errors, not last value wins',
    () {
      for (final rejected in [
        sample.replaceFirst('"version":1,', '"version":2,"version":1,'),
        sample.replaceFirst(
          '"preferences":',
          '"preferences":{},"preferences":',
        ),
        sample.replaceFirst('"theme":', '"theme":"dark","theme":'),
        sample.replaceFirst(
          '"reduceMotion":',
          r'"reduce\u004dotion":true,"reduceMotion":',
        ),
      ]) {
        expect(
          previewPortableSettings(rejected, current: current),
          PortableSettingsIssue.invalidDocument,
        );
      }
    },
  );

  test(
    'bounds both UTF-16 early rejection and actual UTF-8 bytes before parsing',
    () {
      expect(
        previewPortableSettings(
          ' ' * (portableSettingsMaxBytes + 1),
          current: current,
        ),
        PortableSettingsIssue.tooLarge,
      );
      final wide = '雪' * portableSettingsMaxBytes;
      expect(
        previewPortableSettings(wide, current: current),
        PortableSettingsIssue.tooLarge,
      );
      final atLimit = sample.padRight(portableSettingsMaxBytes);
      expect(
        previewPortableSettings(atLimit, current: current),
        isA<PortableSettingsPreview>(),
      );
    },
  );
}
