import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart' show formatBytes;
import '../core/pbs_browser.dart';
import 'components.dart';

class OpenPbsBrowserButton extends StatelessWidget {
  const OpenPbsBrowserButton({super.key});

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('open-pbs-browser'),
    icon: const Icon(Icons.backup_outlined),
    label: const Text('Browse Backup Server'),
    onPressed: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const PbsBrowserPage())),
  );
}

class PbsBrowserPage extends StatefulWidget {
  const PbsBrowserPage({
    super.key,
    this.gatewayFactory = DioPbsBrowserGateway.new,
  });

  final PbsGatewayFactory gatewayFactory;

  @override
  State<PbsBrowserPage> createState() => _PbsBrowserPageState();
}

enum _PbsLevel {
  stores('Datastores', Icons.storage_outlined),
  namespaces('Namespaces', Icons.account_tree_outlined),
  groups('Backup groups', Icons.folder_outlined),
  snapshots('Snapshots', Icons.restore_page_outlined);

  const _PbsLevel(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef _Row = ({
  String title,
  String? subtitle,
  VoidCallback? open,
  PbsVerification? verification,
});
typedef _BrowsePosition = ({String query, int visible});

const _pageSize = 40;

class _PbsBrowserPageState extends State<PbsBrowserPage>
    with WidgetsBindingObserver {
  final _address = TextEditingController();
  final _token = TextEditingController();
  final _secret = TextEditingController();
  final _filter = TextEditingController();
  final _form = GlobalKey<FormState>();
  final _parentPositions = <_BrowsePosition>[];

  PbsBrowserGateway? _gateway;
  _PbsLevel _level = _PbsLevel.stores;
  String? _server;
  String? _version;
  String? _store;
  String? _namespace;
  PbsGroup? _group;
  String? _error;
  List<_Row> _rows = const [];
  PbsVerification? _verification;
  bool _partial = false;
  bool _busy = false;
  int _sequence = 0;
  int _visible = _pageSize;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sequence++;
    _gateway?.close();
    _address.dispose();
    _token.dispose();
    _secret.dispose();
    _filter.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _disconnect(clearAddress: true);
    }
  }

  void _disconnect({bool clearAddress = false, String? error}) {
    final gateway = _gateway;
    _sequence++;
    gateway?.close();
    if (clearAddress) _address.clear();
    _token.clear();
    _secret.clear();
    _filter.clear();
    _parentPositions.clear();
    if (!mounted) return;
    setState(() {
      _gateway = null;
      _server = null;
      _version = null;
      _store = null;
      _namespace = null;
      _group = null;
      _level = _PbsLevel.stores;
      _verification = null;
      _busy = false;
      _error = error;
      _partial = false;
      _rows = const [];
      _visible = _pageSize;
    });
  }

  Future<void> _connect() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    final PbsConnection connection;
    try {
      connection = PbsConnection(
        address: _address.text,
        tokenId: _token.text,
        secret: _secret.text,
      );
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    FocusScope.of(context).unfocus();
    _token.clear();
    _secret.clear();
    final PbsBrowserGateway gateway;
    try {
      gateway = widget.gatewayFactory(connection);
    } catch (_) {
      _disconnect(error: 'Could not open the PBS connection.');
      return;
    }
    _gateway?.close();
    _gateway = gateway;
    _server = connection.origin.authority;
    await _load();
  }

  void _setRows<T>(
    PbsRows<T> result,
    _Row Function(T) make,
    bool Function() isCurrent,
  ) {
    _rows = result.items
        .map((value) {
          final row = make(value);
          final open = row.open;
          return (
            title: row.title,
            verification: row.verification,
            subtitle: row.subtitle,
            // A queued tap must not reuse a row with a different parent, a
            // refreshed list, or a newly connected PBS session.
            open: open == null
                ? null
                : () {
                    if (isCurrent()) open();
                  },
          );
        })
        .toList(growable: false);
    _partial = result.truncated || result.malformed != 0;
  }

  Future<void> _load({int visible = _pageSize}) async {
    final gateway = _gateway;
    if (gateway == null || _busy) return;
    final request = ++_sequence;
    bool current() =>
        mounted && request == _sequence && identical(gateway, _gateway);
    final level = _level;
    setState(() {
      _busy = true;
      _error = null;
      _rows = const [];
      _partial = false;
      _visible = visible;
    });
    try {
      switch (level) {
        case _PbsLevel.stores:
          final result = await gateway.open();
          if (!current()) return;
          setState(() {
            _version = result.version;
            _setRows(
              result.stores,
              (value) => (
                title: value,
                subtitle: null,
                verification: null,
                open: () => _open(_PbsLevel.namespaces, store: value),
              ),
              current,
            );
          });
        case _PbsLevel.namespaces:
          final result = await gateway.namespaces(_store!);
          if (!current()) return;
          setState(
            () => _setRows(
              result,
              (value) => (
                title: _nsLabel(value),
                subtitle: null,
                verification: null,
                open: () => _open(_PbsLevel.groups, namespace: value),
              ),
              current,
            ),
          );
        case _PbsLevel.groups:
          final result = await gateway.groups(_store!, _namespace!);
          if (!current()) return;
          setState(
            () => _setRows(
              result,
              (value) => (
                title: '${value.type}/${value.id}',
                subtitle: value.count == null
                    ? null
                    : '${value.count} reported snapshots',
                verification: null,
                open: () => _open(_PbsLevel.snapshots, group: value),
              ),
              current,
            ),
          );
        case _PbsLevel.snapshots:
          final result = await gateway.snapshots(_store!, _namespace!, _group!);
          if (!current()) return;
          setState(
            () => _setRows(
              result,
              (value) => (
                title:
                    '${value.time.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC',
                subtitle: _snapshotSubtitle(value),
                verification: value.verification,
                open: null,
              ),
              current,
            ),
          );
      }
    } on PbsFailure catch (error) {
      if (!current()) return;
      if (_version == null ||
          error.kind == PbsFailureKind.authentication ||
          error.kind == PbsFailureKind.tls ||
          error.kind == PbsFailureKind.redirect) {
        _disconnect(error: error.message);
      } else {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (!current()) return;
      if (_version == null) {
        _disconnect(error: 'Could not open the PBS connection.');
      } else {
        setState(() => _error = 'Could not read this item from PBS.');
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _open(
    _PbsLevel level, {
    String? store,
    String? namespace,
    PbsGroup? group,
  }) {
    if (_busy ||
        _gateway == null ||
        _version == null ||
        level.index != _level.index + 1) {
      return;
    }
    FocusScope.of(context).unfocus();
    _parentPositions.add((query: _filter.text, visible: _visible));
    _filter.clear();
    setState(() {
      _level = level;
      if (store != null) _store = store;
      if (namespace != null) _namespace = namespace;
      if (group != null) _group = group;
    });
    unawaited(_load());
  }

  void _up() {
    final gateway = _gateway;
    if (gateway == null || _level == _PbsLevel.stores) return;
    if (_busy) {
      _sequence++;
      gateway.cancelPendingRead();
    }
    final previous = _PbsLevel.values[_level.index - 1];
    FocusScope.of(context).unfocus();
    final position = _parentPositions.removeLast();
    _filter.text = position.query;
    setState(() {
      _busy = false;
      _level = previous;
      _verification = null;
      if (previous.index < _PbsLevel.snapshots.index) _group = null;
      if (previous.index < _PbsLevel.groups.index) _namespace = null;
      if (previous.index < _PbsLevel.namespaces.index) _store = null;
    });
    unawaited(_load(visible: position.visible));
  }

  String _snapshotSubtitle(PbsSnapshot snapshot) => [
    switch (snapshot.verification) {
      PbsVerification.passed => 'Verification: passed',
      PbsVerification.failed => 'Verification: failed',
      PbsVerification.notReported => 'Verification: not reported',
      PbsVerification.unrecognized => 'Verification: unrecognized result',
    },
    if (snapshot.protected == true) 'Protected',
    if (snapshot.reportedSizeBytes case final size?)
      'Reported size: ${formatBytes(size)}',
  ].join('\n');

  String _nsLabel(String value) => value.isEmpty ? 'Root namespace' : value;

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Required' : null;

  Widget _connectPane() => Form(
    key: _form,
    child: ListView(
      key: const Key('pbs-connect-list'),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const SectionHeading(title: 'Connect to PBS 4.2'),
        const SizedBox(height: 8),
        const Text(
          'Read-only. This session is separate from PVE and is not saved.',
        ),
        const SizedBox(height: 16),
        TextFormField(
          key: const Key('pbs-address'),
          controller: _address,
          enabled: !_busy,
          maxLength: 300,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          validator: _required,
          decoration: const InputDecoration(
            labelText: 'PBS HTTPS address',
            hintText: 'pbs.example:8007',
            counterText: '',
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('pbs-token'),
          controller: _token,
          enabled: !_busy,
          maxLength: 192,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.next,
          validator: _required,
          decoration: const InputDecoration(
            labelText: 'PBS token ID',
            hintText: 'user@pbs!virt',
            counterText: '',
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('pbs-secret'),
          controller: _secret,
          enabled: !_busy,
          maxLength: 256,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.done,
          validator: _required,
          onFieldSubmitted: (_) => _connect(),
          decoration: const InputDecoration(
            labelText: 'Token secret',
            counterText: '',
          ),
        ),
        const SizedBox(height: 16),
        if (_error case final message?)
          MessageCard(text: message, tone: MessageTone.warning),
        FilledButton.icon(
          key: const Key('pbs-connect'),
          onPressed: _busy ? null : _connect,
          icon: const Icon(Icons.login_rounded),
          label: Text(_busy ? 'Connecting…' : 'Connect to PBS'),
        ),
        if (_busy)
          TextButton(
            onPressed: () => _disconnect(),
            child: const Text('Cancel'),
          ),
      ],
    ),
  );

  Widget _verificationFilter() {
    final sequence = _sequence;
    String label(PbsVerification? value) => switch (value) {
      null => 'All results',
      PbsVerification.passed => 'Passed',
      PbsVerification.failed => 'Failed',
      PbsVerification.notReported => 'Not reported',
      PbsVerification.unrecognized => 'Unrecognized',
    };
    return PopupMenuButton<String>(
      key: const Key('pbs-verification-filter'),
      tooltip: 'Filter by reported verification',
      onSelected: (name) {
        if (!mounted ||
            sequence != _sequence ||
            _level != _PbsLevel.snapshots) {
          return;
        }
        setState(() {
          _verification = PbsVerification.values.asNameMap()[name];
          _visible = _pageSize;
        });
      },
      itemBuilder: (_) => [
        for (final state in <PbsVerification?>[null, ...PbsVerification.values])
          CheckedPopupMenuItem<String>(
            key: ValueKey('pbs-verification-${state?.name ?? 'all'}'),
            value: state?.name ?? 'all',
            checked: _verification == state,
            child: Text(label(state)),
          ),
      ],
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Verification'),
        subtitle: Text(label(_verification)),
        trailing: const Icon(Icons.arrow_drop_down),
      ),
    );
  }

  Widget _browserPane() {
    final query = _filter.text.trim().toLowerCase();
    final matches = _rows
        .where(
          (row) =>
              (_verification == null || row.verification == _verification) &&
              (query.isEmpty || row.title.toLowerCase().contains(query)),
        )
        .toList(growable: false);
    return ListView(
      key: ValueKey('pbs-${_level.name}'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      children: [
        Text('PBS $_version · $_server'),
        if (_store case final store?) Text('Datastore: $store'),
        if (_namespace case final namespace?)
          Text('Namespace: ${_nsLabel(namespace)}'),
        if (_group case final group?) Text('Group: ${group.type}/${group.id}'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (_level != _PbsLevel.stores)
              OutlinedButton.icon(
                key: const Key('pbs-up'),
                onPressed: _up,
                icon: const Icon(Icons.arrow_upward_rounded),
                label: const Text('Up one level'),
              ),
            TextButton.icon(
              key: const Key('pbs-reload'),
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Reload'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SectionHeading(title: _level.label),
        const SizedBox(height: 8),
        if (_busy)
          const LinearProgressIndicator(semanticsLabel: 'Reading from PBS')
        else if (_error case final message?)
          MessageCard(text: message, tone: MessageTone.warning)
        else ...[
          if (_partial)
            const MessageCard(
              text:
                  'Some response rows were omitted or exceed this preview’s limit.',
              tone: MessageTone.warning,
            ),
          if (_level == _PbsLevel.snapshots && _rows.isNotEmpty) ...[
            const Text('Reported by PBS. A pass is not a restore test.'),
            const SizedBox(height: 8),
          ],
          if (_rows.length > 1 || query.isNotEmpty) ...[
            TextField(
              key: const Key('pbs-filter'),
              controller: _filter,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              maxLength: 128,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() => _visible = _pageSize),
              decoration: InputDecoration(
                labelText: 'Filter loaded results',
                prefixIcon: const Icon(Icons.search_rounded),
                counterText: '',
                suffixIcon: _filter.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear filter',
                        onPressed: () => setState(() {
                          _filter.clear();
                          _visible = _pageSize;
                        }),
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (_level == _PbsLevel.snapshots &&
              (_rows.length > 1 || _verification != null))
            _verificationFilter(),
          if (_rows.isEmpty)
            MessageCard(
              text: _partial
                  ? 'No usable ${_level.label.toLowerCase()} in this response.'
                  : 'No ${_level.label.toLowerCase()} visible to this token.',
              tone: _partial ? MessageTone.warning : MessageTone.neutral,
            )
          else if (matches.isEmpty)
            const MessageCard(text: 'No matches in the loaded results.'),
          for (final row in matches.take(_visible))
            Card(
              child: ListTile(
                leading: Icon(_level.icon),
                title: Text(row.title),
                subtitle: row.subtitle == null ? null : Text(row.subtitle!),
                trailing: row.open == null
                    ? null
                    : const Icon(Icons.chevron_right_rounded),
                onTap: row.open,
              ),
            ),
          if (matches.length > _visible)
            OutlinedButton(
              onPressed: () => setState(() => _visible += _pageSize),
              child: const Text('Show more'),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _version == null || _level == _PbsLevel.stores,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _up();
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text(
          'Backup Server',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_version != null)
            IconButton(
              key: const Key('pbs-disconnect'),
              onPressed: () => _disconnect(clearAddress: true),
              icon: const Icon(Icons.link_off_rounded),
              tooltip: 'Disconnect PBS',
            ),
        ],
      ),
      body: SafeArea(child: _version == null ? _connectPane() : _browserPane()),
    ),
  );
}
