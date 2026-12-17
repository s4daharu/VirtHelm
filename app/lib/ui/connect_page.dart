import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'components.dart';
import 'pbs_browser_page.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.controller, this.profile});

  final AppController controller;
  final ConnectionProfile? profile;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

enum _ConnectionOperation { testing, saving }

class _ConnectPageState extends State<ConnectPage> with WidgetsBindingObserver {
  final serverForm = GlobalKey<FormState>();
  final credentialForm = GlobalKey<FormState>();
  final alias = TextEditingController();
  final endpoint = TextEditingController();
  final tokenId = TextEditingController();
  final tokenSecret = TextEditingController();

  int step = 0;
  String? error;
  _ConnectionOperation? operation;
  bool saveFailed = false;
  bool get busy => operation != null;
  bool showSecret = false;
  bool allowInvalidCertificates = false;
  ConnectionCheckResult? checkResult;

  bool get editing => widget.profile != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final profile = widget.profile;
    if (profile != null) {
      alias.text = profile.name;
      endpoint.text = profile.endpoint;
      allowInvalidCertificates = profile.allowInvalidCertificates;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    alias.dispose();
    endpoint.dispose();
    tokenId.dispose();
    tokenSecret.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && showSecret) {
      setState(() => showSecret = false);
    }
  }

  String? _nameError(String? value) =>
      value == null || value.trim().isEmpty ? 'Enter a name' : null;

  String? _endpointError(String? value) {
    if (value == null || value.trim().isEmpty) return 'Enter the HTTPS URL';
    try {
      normalizePveEndpoint(value);
      return null;
    } on FormatException catch (caught) {
      return caught.message;
    }
  }

  String? _tokenIdError(String? value) {
    final id = value?.trim() ?? '';
    if (!editing) return id.isEmpty ? 'Enter the token ID' : null;
    if (id.isEmpty && tokenSecret.text.isEmpty) return null;
    return id.isEmpty ? 'Enter the token ID or clear the token secret' : null;
  }

  String? _tokenSecretError(String? value) {
    final secret = value ?? '';
    if (!editing) return secret.isEmpty ? 'Enter the secret' : null;
    if (secret.isEmpty && tokenId.text.trim().isEmpty) return null;
    return secret.isEmpty ? 'Enter the secret or clear the token ID' : null;
  }

  String _errorMessage(Object caught, {required bool saving}) =>
      caught is PveFailure
      ? caught.message
      : caught is FormatException
      ? caught.message
      : saving
      ? 'Could not save or open this connection. Check local secure storage and try again.'
      : 'Could not test this connection. Check the server settings and try again.';

  void _invalidateCheck([String? _]) {
    if (checkResult == null && error == null) return;
    setState(() {
      checkResult = null;
      error = null;
    });
  }

  void _next() {
    if (busy) return;
    if (step == 0) {
      if (serverForm.currentState?.validate() != true) return;
      FocusScope.of(context).unfocus();
      setState(() {
        step = 1;
        error = null;
        checkResult = null;
      });
      return;
    }
    if (step == 1) {
      if (credentialForm.currentState?.validate() != true) return;
      FocusScope.of(context).unfocus();
      setState(() {
        step = 2;
        showSecret = false;
        error = null;
        checkResult = null;
      });
    }
  }

  void _back() {
    if (busy || step == 0) return;
    FocusScope.of(context).unfocus();
    setState(() {
      step--;
      showSecret = false;
      error = null;
      checkResult = null;
    });
  }

  Future<bool> _confirmInsecureAttempt() async {
    if (!allowInvalidCertificates) return true;
    final address = normalizePveEndpoint(endpoint.text);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Disable certificate verification?'),
        content: Text(
          'Server: $address\n\n'
          'The server identity will not be verified. An attacker could '
          'steal your API token, read data, or change commands, even on a '
          'local network. HTTPS encryption alone does not prevent this.\n\n'
          'This exception is saved for this connection, including future '
          'sessions. Prefer a trusted certificate and VPN.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Connect without verification'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _runCheck() async {
    if (busy || step != 2) return;
    if (!await _confirmInsecureAttempt() || !mounted) return;
    setState(() {
      operation = _ConnectionOperation.testing;
      saveFailed = false;
      error = null;
      checkResult = null;
    });
    try {
      final result = await widget.controller.verifyConnectionConfiguration(
        existingProfileId: widget.profile?.id,
        name: alias.text,
        address: endpoint.text,
        tokenId: tokenId.text,
        secret: tokenSecret.text,
        allowInvalidCertificates: allowInvalidCertificates,
      );
      if (!mounted) return;
      setState(() => checkResult = result);
    } catch (caught) {
      if (mounted) setState(() => error = _errorMessage(caught, saving: false));
    } finally {
      if (mounted) setState(() => operation = null);
    }
  }

  Future<void> submit() async {
    if (busy || checkResult?.inventoryAccessible != true) return;
    if (!await _confirmInsecureAttempt() || !mounted) return;
    setState(() {
      operation = _ConnectionOperation.saving;
      saveFailed = false;
      error = null;
    });
    try {
      final address = normalizePveEndpoint(endpoint.text);
      if (editing) {
        await widget.controller.updateConnection(
          profileId: widget.profile!.id,
          name: alias.text,
          address: address,
          tokenId: tokenId.text,
          secret: tokenSecret.text,
          allowInvalidCertificates: allowInvalidCertificates,
        );
      } else {
        await widget.controller.connect(
          name: alias.text,
          address: address,
          tokenId: tokenId.text,
          secret: tokenSecret.text,
          allowInvalidCertificates: allowInvalidCertificates,
        );
      }
      if (!mounted) return;
      tokenSecret.clear();
      setState(() => checkResult = null);
      if (Navigator.of(context).canPop()) {
        setState(() => operation = null);
        await WidgetsBinding.instance.endOfFrame;
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
    } catch (caught) {
      if (mounted) {
        setState(() {
          error = _errorMessage(caught, saving: true);
          checkResult = null;
          saveFailed = true;
        });
      }
    } finally {
      if (mounted && busy) setState(() => operation = null);
    }
  }

  Widget _progress(BuildContext context) {
    const labels = ['Server', 'API token', 'Verify'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Step ${step + 1} of 3 • ${labels[step]}',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Row(
            children: [
              for (var index = 0; index < labels.length; index++) ...[
                if (index != 0) const SizedBox(width: 6),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: index <= step ? 1 : 0,
                      minHeight: 5,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _serverStep(BuildContext context) => Form(
    key: serverForm,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Server',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          'Name the connection and enter the exact HTTPS origin you trust.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        TextFormField(
          key: const Key('connection-name'),
          controller: alias,
          decoration: const InputDecoration(
            labelText: 'Connection name',
            hintText: 'Home Lab',
          ),
          textInputAction: TextInputAction.next,
          validator: _nameError,
          onChanged: _invalidateCheck,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('connection-url'),
          controller: endpoint,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          autofillHints: const [AutofillHints.url],
          decoration: const InputDecoration(
            labelText: 'Server URL',
            hintText: 'https://pve.example:8006',
          ),
          textInputAction: TextInputAction.done,
          validator: _endpointError,
          onChanged: _invalidateCheck,
          onFieldSubmitted: (_) => _next(),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          key: const Key('connection-tls-toggle'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Disable certificate verification'),
          subtitle: const Text(
            'Insecure: intended only for a deliberately trusted lab origin. '
            'A successful check will not prove the server identity.',
          ),
          value: allowInvalidCertificates,
          onChanged: busy
              ? null
              : (value) => setState(() {
                  allowInvalidCertificates = value;
                  checkResult = null;
                  error = null;
                }),
        ),
        const _ConnectionHelpButton(),
      ],
    ),
  );

  Widget _credentialStep(BuildContext context) => Form(
    key: credentialForm,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'API token',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          editing
              ? 'Leave both token fields blank to keep the encrypted saved token.'
              : 'Use a least-privilege Proxmox API token. The secret is stored in Android secure storage.',
        ),
        const SizedBox(height: 20),
        TextFormField(
          key: const Key('connection-token-id'),
          controller: tokenId,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          autofillHints: const [AutofillHints.username],
          decoration: const InputDecoration(
            labelText: 'API token identifier',
            hintText: 'operator@pve!virthelm',
          ),
          textInputAction: TextInputAction.next,
          validator: _tokenIdError,
          onChanged: _invalidateCheck,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('connection-token-secret'),
          controller: tokenSecret,
          obscureText: !showSecret,
          enableSuggestions: false,
          autocorrect: false,
          enableIMEPersonalizedLearning: false,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _next(),
          decoration: InputDecoration(
            labelText: 'API token secret',
            suffixIcon: IconButton(
              tooltip: showSecret ? 'Hide token' : 'Show token',
              onPressed: () {
                final state = WidgetsBinding.instance.lifecycleState;
                if (showSecret ||
                    state == null ||
                    state == AppLifecycleState.resumed) {
                  setState(() => showSecret = !showSecret);
                }
              },
              icon: Icon(
                showSecret
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
            ),
          ),
          validator: _tokenSecretError,
          onChanged: _invalidateCheck,
        ),
        const SizedBox(height: 16),
        const MessageCard(
          icon: Icons.shield_outlined,
          title: 'Credential handling',
          text:
              'VirtHelm never displays the stored token after saving it. '
              'The next step uses read-only version and inventory requests.',
        ),
      ],
    ),
  );

  Widget _verificationResult(ConnectionCheckResult result) {
    final verified = result.certificateVerificationEnabled;
    final access = result.inventoryAccessible;
    final title = access
        ? verified
              ? 'Connection verified'
              : 'Server responded'
        : switch (result.inventoryStatus) {
            401 => 'Token authentication failed',
            403 => 'Inventory permission blocked',
            _ => 'Inventory access not confirmed',
          };
    final inventory = access
        ? 'Inventory access confirmed: ${result.nodeCount} '
              '${result.nodeCount == 1 ? 'node' : 'nodes'}, ${result.guestCount} '
              '${result.guestCount == 1 ? 'workload' : 'workloads'}.'
        : result.inventoryMessage ??
              'The API token could not read cluster inventory.';
    return Semantics(
      liveRegion: true,
      child: MessageCard(
        key: const Key('connection-verification-result'),
        title: title,
        tone: access && verified ? MessageTone.success : MessageTone.warning,
        icon: access && verified
            ? Icons.verified_outlined
            : Icons.warning_amber_rounded,
        text: [
          'PVE ${result.serverVersion}',
          verified
              ? 'Certificate and hostname verification passed.'
              : 'TLS identity verification was disabled for this check.',
          inventory,
          if (!access)
            switch (result.inventoryStatus) {
              401 => 'Go back to review the token ID and secret.',
              403 =>
                'Check the token’s inventory permissions in Proxmox, then test again.',
              _ => 'Saving is unavailable until inventory access is confirmed.',
            },
        ].join('\n\n'),
      ),
    );
  }

  Widget _verifyStep(BuildContext context) {
    final address = normalizePveEndpoint(endpoint.text);
    final replacementToken =
        tokenId.text.trim().isNotEmpty || tokenSecret.text.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Verify connection',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          checkResult?.inventoryAccessible == true
              ? 'Review the result and server details before saving.'
              : 'Review the server before running a read-only test.',
        ),
        if (error case final message?) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: MessageCard(
              title: saveFailed
                  ? 'Could not save connection'
                  : 'Connection test failed',
              text: message,
              tone: MessageTone.error,
            ),
          ),
        ],
        if (checkResult case final result?) ...[
          const SizedBox(height: 12),
          _verificationResult(result),
          if (result.inventoryAccessible)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const Key('connection-retest'),
                onPressed: busy ? null : _runCheck,
                child: const Text('Test again'),
              ),
            ),
        ],
        if (!busy &&
            ((error != null && !saveFailed) ||
                checkResult?.inventoryAccessible == false))
          const _ConnectionHelpButton(),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  alias.text.trim(),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(address),
                const SizedBox(height: 12),
                Text(
                  allowInvalidCertificates
                      ? 'TLS UNVERIFIED — certificate and hostname verification disabled'
                      : 'TLS verification required',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: allowInvalidCertificates
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  editing && !replacementToken
                      ? 'Credential: keep encrypted saved token'
                      : 'Credential: ${editing ? 'replacement' : 'new'} API token',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          editing
              ? 'Saving performs the same verification again and disables any '
                    'scheduled background check for this connection. Re-enable '
                    'scheduled checks from Connections after reviewing the new settings.'
              : 'Saving performs the same verification again so a stale test result '
                    'cannot authorize a changed server or token.',
          style: Theme.of(context).textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _footer(BuildContext context) {
    final showSave =
        operation == _ConnectionOperation.saving ||
        checkResult?.inventoryAccessible == true;
    final primary = FilledButton(
      key: Key(
        step < 2
            ? 'connection-next'
            : showSave
            ? 'connection-save'
            : 'connection-test',
      ),
      onPressed: busy
          ? null
          : step < 2
          ? _next
          : showSave
          ? submit
          : _runCheck,
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      child: Text(switch (operation) {
        _ConnectionOperation.testing => 'Testing…',
        _ConnectionOperation.saving => 'Saving…',
        null when step < 2 => 'Continue',
        null when showSave => editing ? 'Save changes' : 'Save connection',
        null when checkResult != null => 'Test again',
        null => 'Test connection',
      }, textAlign: TextAlign.center),
    );
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy) ...[
                    const LinearProgressIndicator(
                      minHeight: 3,
                      semanticsLabel: 'Connection request in progress',
                    ),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    key: const Key('connection-action-footer'),
                    children: [
                      if (step > 0) ...[
                        TextButton(
                          key: const Key('connection-back'),
                          onPressed: busy ? null : _back,
                          child: const Text('Back'),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(child: primary),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasProfile = widget.controller.profiles.isNotEmpty;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: editing
            ? AppBar(title: const Text('Edit Proxmox connection'))
            : hasProfile
            ? AppBar(title: const Text('Add Proxmox connection'))
            : null,
        body: Column(
          children: [
            Expanded(
              child: SafeArea(
                bottom: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: SingleChildScrollView(
                      key: ValueKey('connection-step-$step'),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 36),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!editing && !hasProfile && step == 0) ...[
                            const WorkspaceIntro(
                              icon: Icons.hub_rounded,
                              eyebrow: 'VIRTHELM',
                              title: 'Connect to Proxmox VE',
                              description:
                                  'Add a server with a least-privilege API token. '
                                  'VirtHelm verifies access before saving.',
                            ),
                            const SizedBox(height: 24),
                          ],
                          _progress(context),
                          const SizedBox(height: 24),
                          if (step == 0)
                            _serverStep(context)
                          else if (step == 1)
                            _credentialStep(context)
                          else
                            _verifyStep(context),
                          if (!hasProfile && !editing) ...[
                            const SizedBox(height: 24),
                            if (step == 0 && !busy) ...[
                              OpenPbsBrowserButton(
                                presetRepository: widget
                                    .controller
                                    .repository
                                    .pbsEndpointPresets,
                              ),
                              const SizedBox(height: 12),
                            ],
                            Text(
                              'VirtHelm is an independent, unofficial Proxmox VE client.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _footer(context),
          ],
        ),
      ),
    );
  }
}

class _ConnectionHelpButton extends StatelessWidget {
  const _ConnectionHelpButton();

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const Key('connection-vpn-guide'),
    icon: const Icon(Icons.help_outline),
    label: const Text('VPN & connection help'),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: const Text('Connection help'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Join your trusted local network or connect an authorized private VPN on this device before testing. '
              'VirtHelm does not set up the VPN. Never expose management ports to the public internet.',
            ),
            for (final (issue, advice) in const [
              (
                'Server not found',
                'Check the HTTPS hostname and whether your VPN uses the private DNS server.',
              ),
              (
                'Timeout or refusal',
                'Confirm the port, VPN route and firewall rules with your administrator.',
              ),
              (
                'Certificate error',
                'Stop and keep certificate verification on, even over a VPN. Check the hostname, device clock and server certificate chain.',
              ),
              (
                '401: Sign-in failed',
                'Check the API token ID, secret and expiry. Do not share your secret.',
              ),
              (
                '403: Access denied',
                'Ask your administrator to check the user and token permissions. Request only the access you need.',
              ),
            ]) ...[
              const SizedBox(height: 16),
              Text(issue, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(advice),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );
}
