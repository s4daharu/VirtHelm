import 'package:flutter/material.dart';

import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/rejected_connection_recovery.dart';
import 'app_lock_screen.dart';
import 'settings_ledger.dart';

/// ModalRoute.isCurrent alone cannot detect a cover/uncover between frames.
class RejectedConnectionRecoveryRoute
    extends MaterialPageRoute<ReplacementOutcome> {
  RejectedConnectionRecoveryRoute({
    required this.recovery,
    required String profileName,
  }) : super(
         builder: (_) =>
             _RecoveryPage(recovery: recovery, profileName: profileName),
       );

  final RejectedConnectionRecovery recovery;
  bool _covered = false;
  VoidCallback? _onCover;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) {
      _covered = true;
      recovery.retire();
      _onCover?.call();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  bool didPop(ReplacementOutcome? result) {
    if (super.didPop(result)) {
      recovery.retire();
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    recovery.retire();
    super.dispose();
  }
}

class _RecoveryPage extends StatefulWidget {
  const _RecoveryPage({required this.recovery, required this.profileName});

  final RejectedConnectionRecovery recovery;
  final String profileName;

  @override
  State<_RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends State<_RecoveryPage>
    with WidgetsBindingObserver {
  final _token = TextEditingController();
  final _secret = TextEditingController();
  RejectedConnectionRecoveryRoute? _route;
  AppLockController? _lock;
  bool _busy = false;
  bool _acceptedInsecure = false;
  bool _ended = false;
  bool _clearScheduled = false;
  ReplacementOutcome? _outcome;

  bool get _visible {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        !_ended &&
        (_route?.isCurrent ?? false) &&
        (_route?._covered == false) &&
        (_lock?.accessible ?? true) &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  bool get _complete =>
      _outcome == ReplacementOutcome.saved ||
      _outcome == ReplacementOutcome.storageNotSaved ||
      _outcome == ReplacementOutcome.storageUnconfirmed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context) as RejectedConnectionRecoveryRoute?;
    if (!identical(route, _route)) {
      _route?._onCover = null;
      _route = route;
      route?._onCover = _retire;
    }
    final lock = AppLockScope.maybeOf(context);
    if (!identical(_lock, lock)) {
      _lock?.removeListener(_checkLock);
      _lock = lock;
      _lock?.addListener(_checkLock);
    }
    if (_route?._covered == true || _lock?.accessible == false) _retire();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retire();
  }

  void _checkLock() {
    if (_lock?.accessible == false) _retire();
  }

  void _retire() {
    _ended = true;
    widget.recovery.retire();
    if (_clearScheduled) return;
    _clearScheduled = true;
    // Navigator can change route ownership during a build. Wipe after that
    // frame rather than notifying attached text fields during route updates.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _token.clear();
      _secret.clear();
      setState(() {
        _acceptedInsecure = false;
        _busy = false;
        _outcome = null;
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lock?.removeListener(_checkLock);
    _route?._onCover = null;
    widget.recovery.retire();
    _token.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_visible || _busy || _complete || widget.recovery.retired) return;
    final candidate = ApiCredentials(
      tokenId: _token.text.trim(),
      secret: _secret.text,
    );
    if (!candidate.isValid) {
      setState(() => _outcome = ReplacementOutcome.invalidInput);
      return;
    }
    final insecure = _acceptedInsecure;
    if (widget.recovery.scope.allowInvalidCertificates && !insecure) {
      setState(() => _outcome = ReplacementOutcome.insecureOriginNotConfirmed);
      return;
    }
    _token.clear();
    _secret.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _acceptedInsecure = false;
      _outcome = null;
    });
    final result = await widget.recovery.replace(
      candidate,
      acceptsSavedInsecureOrigin: insecure,
    );
    // Storage completion can legitimately arrive after the route is gone.
    // That is recorded by the storage owner, never shown on another route.
    if (!_visible) return;
    setState(() {
      _busy = false;
      _outcome = result;
    });
  }

  Widget _field(Key key, String label, TextEditingController controller) =>
      TextField(
        key: key,
        controller: controller,
        enabled: !_busy,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        autofillHints: null,
        decoration: InputDecoration(labelText: label),
      );

  String? get _message => switch (_outcome) {
    null || ReplacementOutcome.checking => null,
    ReplacementOutcome.invalidInput =>
      'Enter the replacement token ID and secret.',
    ReplacementOutcome.insecureOriginNotConfirmed =>
      'Confirm the saved TLS exception before verifying the token.',
    ReplacementOutcome.rejected =>
      'The server rejected the replacement token. Review the ID and secret.',
    ReplacementOutcome.denied =>
      'This token could not read inventory. Check its access in Proxmox.',
    ReplacementOutcome.unavailable =>
      'Could not verify the replacement. Nothing was saved.',
    ReplacementOutcome.storageUnavailable =>
      'Could not start saving the replacement token.',
    ReplacementOutcome.storageNotSaved =>
      'The replacement token is not in local storage. Check the saved connection.',
    ReplacementOutcome.expired => 'Reopen connection recovery to try again.',
    ReplacementOutcome.saved => 'Replacement token saved.',
    ReplacementOutcome.storageUnconfirmed =>
      'Could not confirm the local save. Check the saved connection before trying again.',
  };

  @override
  Widget build(BuildContext context) {
    final scope = widget.recovery.scope;
    final expired =
        _ended ||
        _route?._covered == true ||
        (_outcome == ReplacementOutcome.expired);
    return Scaffold(
      appBar: AppBar(title: const Text('Recover connection')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (expired)
                Semantics(
                  liveRegion: true,
                  child: const Text('Reopen connection recovery to try again.'),
                )
              else ...[
                const SettingsCaption('Saved connection'),
                Text(
                  widget.profileName,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  scope.endpoint,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  scope.allowInvalidCertificates
                      ? 'Certificate verification is disabled for this saved connection.'
                      : 'Certificate verification stays on.',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: scope.allowInvalidCertificates
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                ),
                if (!_complete) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'VirtHelm checks the replacement token with read-only '
                    'version and inventory requests before saving it on this device. '
                    'This does not create or revoke a Proxmox token. '
                    'Scheduled checks keep their separately configured token.',
                  ),
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  _field(
                    const Key('replacement-token-id'),
                    'Replacement token ID',
                    _token,
                  ),
                  const SizedBox(height: 12),
                  _field(
                    const Key('replacement-token-secret'),
                    'Replacement token secret',
                    _secret,
                  ),
                  if (scope.allowInvalidCertificates)
                    CheckboxListTile(
                      key: const Key('replacement-confirm-insecure'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Send this token without verifying the server certificate',
                      ),
                      value: _acceptedInsecure,
                      onChanged: _busy
                          ? null
                          : (value) {
                              setState(() => _acceptedInsecure = value == true);
                            },
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('verify-and-replace-token'),
                    onPressed: _busy ? null : _submit,
                    child: Text(
                      _busy ? 'Verifying…' : 'Verify and replace token',
                    ),
                  ),
                ],
                if (_message case final message?) ...[
                  const SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(message)),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
