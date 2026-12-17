import 'package:flutter/material.dart';

import '../core/app_preferences.dart';
import '../core/profile_portability.dart';

/// Read-only route for appearance settings export and comparison. Pass a new
/// current snapshot if the underlying appearance settings change.
class SettingsPortabilityPage extends StatefulWidget {
  const SettingsPortabilityPage({super.key, required this.current});

  final PortableUiPreferences current;

  @override
  State<SettingsPortabilityPage> createState() =>
      _SettingsPortabilityPageState();
}

class _SettingsPortabilityPageState extends State<SettingsPortabilityPage> {
  final _input = TextEditingController();
  PortableSettingsResult? _result;
  bool _settingsChanged = false;

  @override
  void didUpdateWidget(covariant SettingsPortabilityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final preview = _result;
    if (preview is PortableSettingsPreview &&
        !preview.isBasedOn(widget.current)) {
      _result = null;
      _settingsChanged = true;
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _textChanged(String value) {
    final fits = portableSettingsFits(value);
    // Do not truncate a paste into a potentially valid but different document.
    if (!fits) _input.clear();
    setState(() {
      _settingsChanged = false;
      _result = fits ? null : PortableSettingsIssue.tooLarge;
    });
  }

  void _preview() {
    FocusScope.of(context).unfocus();
    final result = previewPortableSettings(
      _input.text,
      current: widget.current,
    );
    // A rejected paste may contain unrelated private information.
    if (result is PortableSettingsIssue) _input.clear();
    setState(() {
      _settingsChanged = false;
      _result = result;
    });
  }

  String _label(PortableSetting field) => switch (field) {
    PortableSetting.theme => 'Theme',
    PortableSetting.highContrast => 'High contrast',
    PortableSetting.reduceMotion => 'Reduce motion',
    PortableSetting.showNodeMetrics => 'Show node metrics',
  };

  String _value(PortableSetting field, PortableUiPreferences snapshot) =>
      field == PortableSetting.theme
      ? switch (snapshot.theme) {
          AppThemePreference.system => 'Device theme',
          AppThemePreference.light => 'Light',
          AppThemePreference.dark => 'Dark',
          AppThemePreference.amoled => 'AMOLED black',
        }
      : field.valueIn(snapshot) == true
      ? 'On'
      : 'Off';

  Widget _status(String message) =>
      Semantics(liveRegion: true, child: Text(message));

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Appearance settings',
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Copy your appearance settings or compare an export. Previewing does not change this device.',
              ),
              const SizedBox(height: 12),
              ExpansionTile(
                title: const Text('Export appearance settings'),
                tilePadding: EdgeInsets.zero,
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SelectableText(exportPortableSettings(widget.current)),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('settings-portability-input'),
                controller: _input,
                decoration: const InputDecoration(
                  labelText: 'Paste appearance settings',
                ),
                minLines: 2,
                maxLines: 5,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                onChanged: _textChanged,
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('settings-portability-preview'),
                onPressed: _input.text.trim().isEmpty ? null : _preview,
                child: const Text('Preview differences'),
              ),
              const SizedBox(height: 12),
              if (_settingsChanged)
                _status('Current settings changed. Preview again.'),
              if (result is PortableSettingsIssue)
                _status(switch (result) {
                  PortableSettingsIssue.tooLarge =>
                    'The export exceeds the 2 KiB limit.',
                  PortableSettingsIssue.invalidDocument =>
                    'This is not a valid appearance settings export.',
                  PortableSettingsIssue.unsupportedVersion =>
                    'This export uses an unsupported version.',
                }),
              if (result is PortableSettingsPreview)
                if (result.changedFields.isEmpty)
                  _status('No differences from current settings.')
                else ...[
                  _status('Proposed changes only. Nothing was applied.'),
                  for (final field in result.changedFields)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _label(field),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text('Current: ${_value(field, result.current)}'),
                            Text('Proposed: ${_value(field, result.proposed)}'),
                          ],
                        ),
                      ),
                    ),
                ],
            ],
          ),
        ),
      ),
    );
  }
}
