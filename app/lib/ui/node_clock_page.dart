import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/node_clock.dart';
import '../core/models.dart';
import 'components.dart';

class NodeClockPage extends StatefulWidget {
  const NodeClockPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final NodeObservationScope scope;

  @override
  State<NodeClockPage> createState() => _NodeClockPageState();
}

class _NodeClockPageState extends State<NodeClockPage> {
  NodeClock? _result;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired &&
      widget.controller.nodeClockScope(widget.scope.node) == widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _checkScope() {
    if (_expired || _current) return;
    setState(() {
      _expired = true;
      _result = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    setState(() {
      _result = null;
      _error = null;
      _loading = true;
    });
    NodeClock? result;
    String? issue;
    try {
      result = await widget.controller.inspectNodeClock(widget.scope);
      if (result == null) issue = 'No current clock reading.';
    } on PveFailure catch (error) {
      issue = error.status == 403
          ? 'Permission denied. Proxmox checks Sys.Audit on this node.'
          : 'Could not read the node clock.';
    } catch (_) {
      issue = 'Could not read the node clock.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _result = result;
      _error = issue;
      _loading = false;
    });
  }

  static String _utc(DateTime value) =>
      '${value.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

  static String _offset(int minutes) {
    final absolute = minutes.abs();
    String pad(int value) => value.toString().padLeft(2, '0');
    return 'UTC${minutes < 0 ? '−' : '+'}${pad(absolute ~/ 60)}:${pad(absolute % 60)}';
  }

  static String _field<T>(ClockField<T> field, String Function(T) format) {
    final value = field.value;
    if (value != null) return format(value);
    return field.reported ? 'Unrecognized value' : 'Not reported';
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final result = current ? _result : null;
    final offset = result?.offsetMinutes;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Clock and time zone',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload node clock',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: current && !_loading ? () => unawaited(_read()) : null,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!current)
              const MessageCard(
                text: 'This node is no longer current. Reopen from Inspect.',
              )
            else ...[
              Text(
                widget.scope.node,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (widget.controller.active?.allowInvalidCertificates == true)
                const MessageCard(
                  text:
                      'Certificate verification is disabled for this connection.',
                  tone: MessageTone.warning,
                ),
              const SizedBox(height: 8),
              if (_loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Reading node clock',
                )
              else if (_error case final error?)
                MessageCard(text: error, tone: MessageTone.warning)
              else if (result != null) ...[
                _reading(context, 'Reported time', _field(result.utc, _utc)),
                _reading(context, 'Time zone', _field(result.zone, (v) => v)),
                _reading(
                  context,
                  'Offset at reading',
                  offset == null ? 'Unavailable' : _offset(offset),
                ),
                const SizedBox(height: 8),
                const Text('Snapshot only. Clock synchronization not checked.'),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _reading(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        Text(value, style: Theme.of(context).textTheme.titleMedium),
      ],
    ),
  );
}
