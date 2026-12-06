import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/ceph_status.dart';
import '../core/models.dart';
import 'components.dart';

class CephStatusPage extends StatefulWidget {
  const CephStatusPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final ClusterObservationSession session;

  @override
  State<CephStatusPage> createState() => _CephStatusPageState();
}

class _CephStatusPageState extends State<CephStatusPage> {
  CephStatusObservation? _status;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired && widget.controller.cephStatusSession == widget.session;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkSession);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkSession);
    super.dispose();
  }

  void _checkSession() {
    if (_current || _expired) return;
    setState(() {
      _expired = true;
      _status = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    setState(() {
      _status = null;
      _error = null;
      _loading = true;
    });
    CephStatusObservation? response;
    String? message;
    try {
      response = await widget.controller.inspectCephStatus(widget.session);
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'This token cannot read Ceph status. Proxmox checks Sys.Audit or Datastore.Audit on /.'
          : 'Could not read Ceph status from Proxmox.';
    } catch (_) {
      message = 'Could not read Ceph status from Proxmox.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _status = response;
      _error =
          message ??
          (response == null ? 'No current observation is available.' : null);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _current ? _status : null;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ceph status'),
        actions: [
          IconButton(
            tooltip: 'Reload Ceph status',
            onPressed: _current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: ListView(
            key: const Key('ceph-status-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              const SectionHeading(
                title: 'Ceph storage',
                trailing: 'READ ONLY',
              ),
              const SizedBox(height: 8),
              const Text(
                'Reported cluster-wide health and raw capacity. This does not verify backup integrity or usable space in a particular pool.',
              ),
              const SizedBox(height: 12),
              if (!_current)
                const MessageCard(
                  text:
                      'The connection changed. Reopen Ceph status from Cluster status.',
                )
              else if (_loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Reading Ceph status',
                )
              else if (_error != null)
                MessageCard(text: _error!)
              else if (status != null && !status.hasData)
                const MessageCard(
                  text: 'Proxmox did not report readable Ceph metrics.',
                )
              else if (status != null) ...[
                _CephCard(
                  title: 'Reported health',
                  children: [
                    Text(
                      switch (status.health) {
                        CephHealth.ok => 'Ceph reports healthy',
                        CephHealth.warning => 'Ceph reports a warning',
                        CephHealth.error => 'Ceph reports an error',
                        CephHealth.notReported => 'Health not reported',
                      },
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: status.health == CephHealth.error
                            ? theme.colorScheme.error
                            : null,
                      ),
                    ),
                  ],
                ),
                _CephCard(
                  title: 'Raw capacity',
                  children: [
                    if (status.hasCapacity) ...[
                      Text('Used: ${formatBytes(status.usedBytes)}'),
                      Text('Total: ${formatBytes(status.totalBytes)}'),
                      Text(
                        'Usage: ${formatPercent(status.usedBytes! / status.totalBytes!)}',
                      ),
                    ] else
                      const Text('Capacity not reported or inconsistent'),
                  ],
                ),
                _CephCard(
                  title: 'Reported object counts',
                  children: [
                    Text(
                      'Degraded: ${status.degradedObjects ?? 'Not reported'}',
                    ),
                    Text(
                      'Misplaced: ${status.misplacedObjects ?? 'Not reported'}',
                    ),
                    Text('Unfound: ${status.unfoundObjects ?? 'Not reported'}'),
                    const SizedBox(height: 4),
                    const Text('Counts are separate signals and may overlap.'),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CephCard extends StatelessWidget {
  const _CephCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    ),
  );
}
