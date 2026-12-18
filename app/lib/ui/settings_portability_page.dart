import 'package:flutter/material.dart';

import '../core/app_lock.dart';
import '../core/app_preferences.dart';
import '../core/profile_portability.dart';
import 'app_lock_screen.dart';
import 'settings_ledger.dart';

/// Tracks every covering route, including dialogs with no secondary
/// animation. Returning to this route never restores the previous epoch.
class SettingsPortabilityRoute extends MaterialPageRoute<void> {
  SettingsPortabilityRoute({required super.builder});

  int _coverEpoch = 0;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _coverEpoch++;
    super.didChangeNext(nextRoute);
  }
}

/// Review route for local display settings. The host may expose a deliberate
/// single-field apply action; raw documents never leave this page.
class SettingsPortabilityPage extends StatefulWidget {
  const SettingsPortabilityPage({
    super.key,
    required this.current,
    this.currentKnown = true,
    this.currentRevision = 0,
    this.displayBusy = false,
    this.readCurrent,
    this.onApply,
  });

  final PortableUiPreferences current;
  final bool currentKnown;
  final int currentRevision;
  final bool displayBusy;
  final Future<PortableSettingsObservation?> Function()? readCurrent;
  final Future<PortableSettingsApplyOutcome> Function(
    PortableSetting field,
    PortableSettingsPreview preview,
    PortableSettingsApplyPermit permit,
  )?
  onApply;

  @override
  State<SettingsPortabilityPage> createState() =>
      _SettingsPortabilityPageState();
}

class _SettingsPortabilityPageState extends State<SettingsPortabilityPage>
    with WidgetsBindingObserver {
  final _input = TextEditingController();
  PortableSettingsResult? _result;
  bool _settingsChanged = false;
  bool _working = false;
  String? _notice;
  ModalRoute<dynamic>? _route;
  AppLockController? _lock;
  int _scopeEpoch = 0;
  (int, int)? _reviewScope;
  PortableSettingsApplyPermit? _pendingPermit;

  (int, int) get _scope => (
    _scopeEpoch,
    switch (_route) {
      final SettingsPortabilityRoute route => route._coverEpoch,
      _ => 0,
    },
  );

  bool get _routeCurrent {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        (_lock?.accessible ?? true) &&
        (_route?.isCurrent ?? false);
  }

  void _retireScope() {
    _scopeEpoch++;
    _pendingPermit?.retire();
  }

  void _lockChanged() {
    if (_lock?.accessible == false) _retireScope();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final lock = AppLockScope.maybeOf(context);
    if (!identical(route, _route) || !identical(lock, _lock)) {
      _retireScope();
      _route = route;
      _lock?.removeListener(_lockChanged);
      _lock = lock;
      lock?.addListener(_lockChanged);
    }
    if (!_routeCurrent) _retireScope();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retireScope();
  }

  @override
  void didUpdateWidget(covariant SettingsPortabilityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final preview = _result;
    if (preview is PortableSettingsPreview &&
        (!widget.currentKnown ||
            preview.observationRevision != widget.currentRevision ||
            !preview.isBasedOn(widget.current))) {
      _result = null;
      _settingsChanged = true;
    }
  }

  @override
  void dispose() {
    _retireScope();
    WidgetsBinding.instance.removeObserver(this);
    _lock?.removeListener(_lockChanged);
    _input.dispose();
    super.dispose();
  }

  void _textChanged(String value) {
    if (_working) return;
    final fits = portableSettingsFits(value);
    // Do not truncate a paste into a potentially valid but different document.
    if (!fits) _input.clear();
    setState(() {
      _settingsChanged = false;
      _notice = null;
      _result = fits ? null : PortableSettingsIssue.tooLarge;
    });
  }

  Future<void> _preview() async {
    if (!_routeCurrent || _working || widget.displayBusy) return;
    FocusScope.of(context).unfocus();
    final source = _input.text;
    final reviewedScope = _scope;
    final validated = previewPortableSettings(source, current: widget.current);
    if (validated is PortableSettingsIssue) {
      // A rejected paste may contain unrelated private information.
      _input.clear();
      setState(() {
        _settingsChanged = false;
        _notice = null;
        _result = validated;
      });
      return;
    }
    final refresh = widget.readCurrent;
    setState(() {
      _working = true;
      _settingsChanged = false;
      _notice = 'Checking current settings…';
      _result = null;
    });
    PortableSettingsObservation? observed;
    try {
      observed = refresh == null
          ? (widget.currentKnown
                ? (
                    preferences: widget.current,
                    revision: widget.currentRevision,
                  )
                : null)
          : await refresh();
    } catch (_) {
      // Do not display a platform error or an unconfirmed value.
    }
    if (!mounted) return;
    final stillCurrent = _routeCurrent && reviewedScope == _scope;
    final sameInput = _input.text == source;
    setState(() {
      _working = false;
      _notice = !sameInput
          ? 'Pasted input changed. Preview again.'
          : observed == null
          ? 'Could not read current settings. Nothing was applied.'
          : null;
      _reviewScope = reviewedScope;
      _result = observed == null || !stillCurrent || !sameInput
          ? null
          : previewPortableSettings(
              source,
              current: observed.preferences,
              observationRevision: observed.revision,
            );
    });
  }

  Future<void> _apply(
    PortableSetting field,
    PortableSettingsPreview preview,
  ) async {
    final apply = widget.onApply;
    if (!_routeCurrent ||
        _working ||
        widget.displayBusy ||
        !widget.currentKnown ||
        apply == null ||
        !identical(_result, preview) ||
        preview.observationRevision != widget.currentRevision ||
        !preview.isBasedOn(widget.current) ||
        !preview.changedFields.contains(field)) {
      return;
    }
    final reviewedScope = _scope;
    if (_reviewScope != reviewedScope) {
      setState(() {
        _settingsChanged = true;
        _result = null;
      });
      return;
    }
    final label = _label(field);
    final permit = PortableSettingsApplyPermit(
      field,
      () => _routeCurrent && _scope == reviewedScope,
    );
    _pendingPermit = permit;
    // Invalidate every button from this comparison before dispatch. A queued
    // double tap or click on a second field cannot reuse the review.
    setState(() {
      _working = true;
      _notice = 'Saving $label…';
      _settingsChanged = false;
      _result = null;
    });
    var outcome = PortableSettingsApplyOutcome.unconfirmed;
    try {
      outcome = await apply(field, preview, permit);
    } catch (_) {
      // Show only fixed app wording for a failed or uncertain write.
    } finally {
      permit.retire();
      _pendingPermit = null;
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      _notice = switch (outcome) {
        PortableSettingsApplyOutcome.saved =>
          '$label saved. Preview again before applying another setting.',
        PortableSettingsApplyOutcome.stale =>
          'Current settings changed or this preview expired. Preview again.',
        PortableSettingsApplyOutcome.busy =>
          'Another display change is in progress. Preview again after it finishes.',
        PortableSettingsApplyOutcome.unconfirmed =>
          'Could not confirm saving $label. Preview again before trying another change.',
      };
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
              const SettingsCaption('Display preferences'),
              const Text(
                'Copy your appearance settings or compare an export. Previewing does not change this device.',
              ),
              const SizedBox(height: 12),
              if (widget.currentKnown)
                ExpansionTile(
                  title: const Text('Export appearance settings'),
                  tilePadding: EdgeInsets.zero,
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(exportPortableSettings(widget.current)),
                  ],
                )
              else
                _status(
                  'Current settings are unconfirmed. Preview to read them again.',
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
                readOnly: _working || widget.displayBusy,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                onChanged: _textChanged,
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('settings-portability-preview'),
                onPressed:
                    _working || widget.displayBusy || _input.text.trim().isEmpty
                    ? null
                    : _preview,
                child: const Text('Preview differences'),
              ),
              const SizedBox(height: 12),
              if (_settingsChanged)
                _status('Current settings changed. Preview again.'),
              if (_notice case final notice?) _status(notice),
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
                  _status(
                    widget.onApply == null
                        ? 'Proposed changes only. Nothing was applied.'
                        : 'Apply one setting at a time. Previewing makes no changes.',
                  ),
                  for (final field in result.changedFields)
                    SettingsRule(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 14,
                          horizontal: 2,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _label(field),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text('Current: ${_value(field, result.current)}'),
                            Text('Proposed: ${_value(field, result.proposed)}'),
                            if (widget.onApply != null) ...[
                              const SizedBox(height: 8),
                              OutlinedButton(
                                key: ValueKey(
                                  'settings-portability-apply-${field.name}',
                                ),
                                onPressed:
                                    _working ||
                                        widget.displayBusy ||
                                        !widget.currentKnown
                                    ? null
                                    : () => _apply(field, result),
                                child: Text('Apply ${_label(field)}'),
                              ),
                            ],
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
