import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/replication_configuration.dart';
import 'components.dart';

class ReplicationConfigurationPage extends StatefulWidget {
  const ReplicationConfigurationPage({
    super.key,
    required this.controller,
    required this.session,
  });
  final AppController controller;
  final ClusterObservationSession session;
  @override
  State<ReplicationConfigurationPage> createState() =>
      _ReplicationConfigurationState();
}

class _ReplicationConfigurationState
    extends State<ReplicationConfigurationPage> {
  ReplicationConfiguration? _result;
  String? _error;
  late final AppController _owner;
  late final ClusterObservationSession _session;
  bool _started = false;
  bool _expired = false;
  bool _covered = false;
  bool _loading = false;
  bool get _current =>
      !_expired &&
      identical(widget.controller, _owner) &&
      widget.session == _session &&
      _owner.replicationConfigurationSession == _session;
  @override
  void initState() {
    super.initState();
    _owner = widget.controller;
    _session = widget.session;
    _owner.addListener(_checkSession);
  }

  @override
  void dispose() {
    _owner.removeListener(_checkSession);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final front = ModalRoute.isCurrentOf(context) == true;
    if (front && !_started) {
      _started = true;
      unawaited(_read());
    } else if (!front && _started) {
      _covered = true;
      _expire();
    }
  }

  @override
  void didUpdateWidget(ReplicationConfigurationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        oldWidget.session != widget.session) {
      _expire();
    }
  }

  void _expire() {
    _expired = true;
    _result = null;
    _error = null;
    _loading = false;
  }

  void _checkSession() {
    if (!mounted || _expired || _current) return;
    setState(_expire);
  }

  Future<void> _read() async {
    if (!mounted ||
        !_current ||
        _loading ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() {
      _loading = true;
      _result = null;
      _error = null;
    });
    ReplicationConfiguration? result;
    String? error;
    try {
      result = await _owner.inspectReplicationConfiguration(_session);
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'Access denied. Proxmox filters replication jobs by VM.Audit on each guest.'
          : 'Could not read replication configuration.';
    } catch (_) {
      error = 'Could not read replication configuration.';
    }
    if (!mounted || !_current || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() {
      _result = result;
      _error =
          error ??
          (result == null ? 'No current observation is available.' : null);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final result = current ? _result : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Replication'),
        actions: [
          IconButton(
            tooltip: 'Reload replication configuration',
            onPressed: current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: ListView.builder(
            key: const Key('replication-configuration-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount: 1 + (result?.entries.length ?? 0),
            itemBuilder: (context, index) {
              if (index != 0) {
                final job = result!.entries[index - 1];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Job ${job.id}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text('Guest ID: ${job.guest}'),
                        Text('Configured target: ${job.target}'),
                        if (job.source case final source?)
                          Text('Stored source marker: $source'),
                        if (job.removal case final removal?)
                          Text('Marked for ${removal.name} removal')
                        else if (job.disabled case final disabled?)
                          Text(
                            'Disable flag: ${disabled ? 'set' : 'explicitly off'}',
                          ),
                      ],
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Replication configuration',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Visible jobs only. These settings do not show when replication last ran, whether it succeeded, or whether a guest can be recovered.',
                  ),
                  const SizedBox(height: 12),
                  if (!current)
                    MessageCard(
                      text: _covered
                          ? 'This view expired. Reopen replication configuration.'
                          : 'The connection changed. Reopen replication configuration.',
                    )
                  else if (_loading)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Reading replication configuration',
                    )
                  else if (_error case final error?)
                    MessageCard(text: error)
                  else if (result != null) ...[
                    if (result.overLimit)
                      const MessageCard(
                        text:
                            'Too many records to check safely. No configuration entries are shown.',
                      )
                    else if (result.partial)
                      const MessageCard(
                        text:
                            'Partial configuration. Some fields or jobs could not be shown.',
                      )
                    else if (result.entries.isEmpty)
                      const MessageCard(
                        text:
                            'No replication jobs were visible to this account.',
                      ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
