import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/node_package_comparison.dart';
import '../core/node_versions.dart';
import 'components.dart';
import 'node_brief.dart';

class NodePackageComparisonPanel extends StatefulWidget {
  const NodePackageComparisonPanel({
    super.key,
    required this.controller,
    required this.scope,
    required this.primary,
    required this.primaryAt,
    required this.peers,
    required this.current,
    required this.back,
  });
  final AppController controller;
  final NodeObservationScope scope;
  final NodeVersions primary;
  final DateTime primaryAt;
  final List<String> peers;
  final bool Function() current;
  final VoidCallback back;
  @override
  State<NodePackageComparisonPanel> createState() => _ComparisonPanelState();
}

class _ComparisonPanelState extends State<NodePackageComparisonPanel> {
  static const _pageSize = 6;
  int _peerOffset = 0, _rowOffset = 0, _ticket = 0;
  String? _name, _issue;
  bool _reading = false;
  NodeVersions? _peer;
  DateTime? _peerAt;
  NodePackageComparison? _comparison;
  bool _valid(int ticket) => mounted && _ticket == ticket && widget.current();
  Iterable<String> get _options =>
      widget.peers.skip(_peerOffset).take(_pageSize);

  void _clear() {
    _ticket++;
    _name = null;
    _peer = null;
    _peerAt = null;
    _comparison = null;
    _issue = null;
    _rowOffset = 0;
    _reading = false;
  }

  Future<void> _read(String peer, int expected) async {
    if (!_valid(expected) || _reading || !_options.contains(peer)) return;
    final c = widget.controller;
    final s = c.nodeVersionsScope(peer);
    final a = widget.scope;
    if (s == null ||
        s.node == a.node ||
        s.session != a.session ||
        s.foregroundEpoch != a.foregroundEpoch ||
        !identical(s.observation, a.observation)) {
      return;
    }
    setState(() {
      _clear();
      _reading = true;
      _name = peer;
    });
    final ticket = _ticket;
    NodeVersions? value;
    String? issue;
    try {
      value = await c.inspectNodeVersions(s);
      if (value == null) {
        issue = 'No current peer result.';
      } else if (value.partial || value.overLimit) {
        issue =
            'Peer package list was incomplete or ambiguous. Comparison withheld.';
      }
    } on PveFailure catch (e) {
      issue = e.status == 403
          ? 'Access denied on this peer. No comparison is available.'
          : 'Could not read this peer’s package versions.';
    } catch (_) {
      issue = 'Could not read this peer’s package versions.';
    }
    if (!_valid(ticket) || c.nodeVersionsScope(peer) != s) return;
    final at = c.nodeVersionsComparisonTime(s);
    if (at == null) return;
    final comparison = value == null
        ? null
        : NodePackageComparison.evaluate(widget.primary, value);
    setState(() {
      _reading = false;
      _issue = issue;
      _peerAt = at;
      _peer = comparison == null ? null : value;
      _comparison = comparison;
    });
  }

  void _pagePeers(int offset, int ticket) {
    if (!_valid(ticket) ||
        _reading ||
        offset < 0 ||
        offset >= widget.peers.length) {
      return;
    }
    setState(() {
      _clear();
      _peerOffset = offset;
    });
  }

  void _pageRows(int offset, int ticket) {
    if (!_valid(ticket) ||
        _reading ||
        offset < 0 ||
        offset >= (_comparison?.rows.length ?? 0)) {
      return;
    }
    setState(() {
      _rowOffset = offset;
      _ticket++;
    });
  }

  String _time(DateTime t) =>
      '${t.toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ')} UTC';

  @override
  Widget build(BuildContext context) {
    final ticket = _ticket;
    final source = widget.scope.node;
    final peer = _name;
    final comparison = _comparison;
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.back();
      },
      child: NodeBriefScaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: widget.back),
          title: const Text('Compare packages'),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            key: const Key('node-package-comparison-list'),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionHeading(
                  title: 'Reported installed versions',
                  trailing: 'READ ONLY',
                ),
                Text('Source: $source · Read at ${_time(widget.primaryAt)}'),
                const Text(
                  'Choose another online node to read its selected Proxmox packages once. These are separate observations, not an update, compatibility or reboot check.',
                ),
                for (final name in _options)
                  OutlinedButton(
                    key: ValueKey('read-node-versions-$name'),
                    onPressed: _reading ? null : () => _read(name, ticket),
                    child: Text('Read peer: $name'),
                  ),
                if (widget.peers.length > _pageSize)
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: _reading || _peerOffset == 0
                            ? null
                            : () => _pagePeers(_peerOffset - _pageSize, ticket),
                        child: const Text('Previous nodes'),
                      ),
                      TextButton(
                        onPressed:
                            _reading ||
                                _peerOffset + _pageSize >= widget.peers.length
                            ? null
                            : () => _pagePeers(_peerOffset + _pageSize, ticket),
                        child: const Text('More nodes'),
                      ),
                    ],
                  ),
                if (_reading) Text('Reading $peer…'),
                if (_peerAt case final at?)
                  Text('Peer: $peer · Response at ${_time(at)}'),
                if (_issue case final issue?) MessageCard(text: issue),
                if (comparison != null && peer != null) ...[
                  Text(
                    '${comparison.differing} differing · ${comparison.equal} matching · ${comparison.oneList} in one list only',
                  ),
                  const Text(
                    'Only in one list means not reported in the other selected list, not necessarily uninstalled.',
                  ),
                  Text(
                    'Reported runtime (separate from installed packages):\n$source · kernel ${widget.primary.runningKernel ?? 'not reported'} · manager ${widget.primary.runningManager ?? 'not reported'}\n$peer · kernel ${_peer?.runningKernel ?? 'not reported'} · manager ${_peer?.runningManager ?? 'not reported'}',
                  ),
                  if (comparison.rows.isEmpty)
                    const Text(
                      'Neither selected list returned installed package rows.',
                    ),
                  for (final row
                      in comparison.rows.skip(_rowOffset).take(_pageSize))
                    NodeBriefRow(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row.name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(switch (row.kind) {
                            PackagePairKind.differing =>
                              'Different reported versions',
                            PackagePairKind.equal =>
                              'Matching reported versions',
                            PackagePairKind.oneList =>
                              'Reported in one list only',
                          }),
                          Text(
                            '$source: ${row.source ?? 'Not reported'}\n$peer: ${row.peer ?? 'Not reported'}',
                          ),
                        ],
                      ),
                    ),
                  if (comparison.rows.length > _pageSize)
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: _rowOffset == 0
                              ? null
                              : () => _pageRows(_rowOffset - _pageSize, ticket),
                          child: const Text('Previous packages'),
                        ),
                        TextButton(
                          onPressed:
                              _rowOffset + _pageSize >= comparison.rows.length
                              ? null
                              : () => _pageRows(_rowOffset + _pageSize, ticket),
                          child: const Text('More packages'),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
