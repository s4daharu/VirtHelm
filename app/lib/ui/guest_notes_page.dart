import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/guest_notes.dart';
import '../core/models.dart';
import 'components.dart';
import 'guest_detail_section.dart';

class GuestNotesPage extends StatefulWidget {
  const GuestNotesPage({
    super.key,
    required this.controller,
    required this.initialScope,
  });

  final AppController controller;
  final GuestNotesScope initialScope;

  @override
  State<GuestNotesPage> createState() => _GuestNotesPageState();
}

class _GuestNotesPageState extends State<GuestNotesPage> {
  GuestNotesScope? _viewScope;
  GuestNotes? _result;
  String? _error;
  bool _loading = false;
  int _request = 0;

  GuestNotesScope? get _scope {
    final initial = widget.initialScope;
    final scope = widget.controller.guestNotesScope(
      profileId: initial.session.profileId,
      generation: initial.session.generation,
      guest: initial.guest,
    );
    return scope?.session == initial.session ? scope : null;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_recheck);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_recheck);
    super.dispose();
  }

  void _recheck() {
    final scope = _scope;
    setState(() {
      if (scope != _viewScope) {
        _request++;
        _viewScope = null;
        _result = null;
        _error = null;
        _loading = false;
      }
    });
  }

  Future<void> _load() async {
    final scope = _scope;
    if (scope == null || _loading) return;
    final request = ++_request;
    setState(() {
      _viewScope = scope;
      _result = null;
      _error = null;
      _loading = true;
    });
    bool current() => mounted && _request == request && _scope == scope;
    try {
      final result = await widget.controller.inspectGuestNotes(scope);
      if (current()) setState(() => _result = result);
    } on PveFailure catch (failure) {
      if (current()) {
        setState(() {
          _error = switch (failure.status) {
            403 => 'This token cannot read the guest’s notes.',
            404 => 'Proxmox could not find this guest.',
            _ => 'Could not load guest notes. Try again.',
          };
        });
      }
    } catch (_) {
      if (current()) setState(() => _error = 'Could not load guest notes.');
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final available = scope != null;
    final showRead = available && scope == _viewScope;
    final guest = widget.initialScope.guest;
    final notes = showRead ? _result : null;
    final error = showRead ? _error : null;
    final busy = showRead && _loading;
    return Scaffold(
      appBar: AppBar(title: const Text('Guest notes')),
      body: ListView(
        key: const Key('guest-notes-list'),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          if (!available)
            const MessageCard(
              title: 'Notes hidden',
              text: 'Return to a current guest on the active connection.',
              tone: MessageTone.warning,
            )
          else ...[
            Text(guest.name, style: Theme.of(context).textTheme.titleLarge),
            Text(
              '${guest.kind == 'lxc' ? 'Container' : 'VM'} ${guest.vmid} · ${guest.node}',
            ),
            const SizedBox(height: 12),
            if (widget.controller.active?.allowInvalidCertificates == true) ...[
              const MessageCard(
                title: 'Certificate verification is disabled',
                text: 'Verify this server before relying on these notes.',
                tone: MessageTone.warning,
              ),
              const SizedBox(height: 8),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const Key('reload-guest-notes'),
                onPressed: busy ? null : _load,
                icon: const Icon(Icons.refresh),
                label: Text(busy ? 'Loading notes…' : 'Reload notes'),
              ),
            ),
            const SizedBox(height: 12),
            if (error != null)
              MessageCard(text: error, tone: MessageTone.error)
            else if (notes != null)
              if (notes.text.isEmpty)
                MessageCard(
                  title: notes.truncated
                      ? 'Notes preview truncated'
                      : 'No notes available',
                  text: notes.truncated
                      ? 'No readable text in the first part of these notes.'
                      : 'Proxmox did not return a description for this guest.',
                )
              else ...[
                GuestDetailSection(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(notes.text, key: const Key('guest-notes-text')),
                  ),
                ),
                if (notes.truncated)
                  const Text('Showing the first part of these notes.'),
              ],
          ],
        ],
      ),
    );
  }
}
