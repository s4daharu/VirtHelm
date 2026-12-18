import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/storage_content.dart';
import 'backup_ledger_row.dart';
import 'components.dart';

class StorageContentPage extends StatefulWidget {
  const StorageContentPage({
    super.key,
    required this.controller,
    required this.scope,
    this.installer = true,
  });

  final AppController controller;
  final StorageContentScope scope;
  final bool installer;

  @override
  State<StorageContentPage> createState() => _StorageContentPageState();
}

class _StorageContentPageState extends State<StorageContentPage> {
  StorageContentKind? _selection;
  StorageContent? _media;
  String? _error;
  bool _loading = false;
  bool _expired = false;
  final _pending = <StorageContentKind>{};
  final _filter = TextEditingController();

  String get _title => widget.installer ? 'Installer media' : 'Guest volumes';

  bool get _current =>
      !_expired &&
      widget.controller.storageContentScope(
            widget.scope.storage.node,
            widget.scope.storage.id,
            installer: widget.installer,
          ) ==
          widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    _filter.dispose();
    super.dispose();
  }

  void _clearResult() {
    _media = null;
    _error = null;
    _filter.clear();
  }

  void _checkScope() {
    if (_expired || _current) return;
    setState(() {
      _expired = true;
      _loading = false;
      _clearResult();
    });
  }

  Future<void> _read(StorageContentKind kind) async {
    if (!_current || !_pending.add(kind)) return;
    setState(() {
      _selection = kind;
      _loading = true;
      _clearResult();
    });
    StorageContent? media;
    String? error;
    try {
      media = await widget.controller.inspectStorageContent(widget.scope, kind);
      if (media == null) error = 'No current result.';
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'Permission denied for this storage.'
          : 'Could not read this storage content.';
    } catch (_) {
      error = 'Could not read this storage content.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _pending.remove(kind);
      if (_selection != kind) return;
      _media = media;
      _error = error;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final current = _current;
    final media = current ? _media : null;
    final entries = media?.entries ?? const <StorageContentEntry>[];
    final query = _filter.text.trim().toLowerCase();
    final matches = query.isEmpty
        ? entries
        : entries
              .where((entry) => entry.name.toLowerCase().contains(query))
              .toList();
    final partial = media?.partial ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Reload ${_title.toLowerCase()}',
            onPressed: current && !_loading && selection != null
                ? () => unawaited(_read(selection))
                : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: CustomScrollView(
          key: const Key('storage-content-list'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!current)
                      MessageCard(
                        text:
                            'This storage is no longer current. Reopen $_title from its overview.',
                      )
                    else ...[
                      BackupBriefLead(
                        icon: widget.installer
                            ? Icons.folder_open_outlined
                            : Icons.storage_outlined,
                        eyebrow: 'STORAGE / CATALOG',
                        title: _title,
                        description:
                            '${widget.scope.storage.id} · ${widget.scope.storage.node}',
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final kind in StorageContentKind.values)
                            if (kind.installer == widget.installer &&
                                widget.scope.storage.contentTypes.contains(
                                  kind.content,
                                ))
                              ChoiceChip(
                                label: Text(kind.label),
                                selected: selection == kind,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.padded,
                                onSelected: _pending.contains(kind)
                                    ? null
                                    : (selected) {
                                        if (selected) unawaited(_read(kind));
                                      },
                              ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_loading)
                        LinearProgressIndicator(
                          semanticsLabel: 'Reading ${_title.toLowerCase()}',
                        )
                      else if (_error case final message?)
                        MessageCard(text: message)
                      else if (media?.overLimit == true)
                        const MessageCard(
                          text:
                              'Too many entries to check for duplicates. No entries shown.',
                        )
                      else if (selection != null) ...[
                        if (entries.length > 1) ...[
                          TextField(
                            key: const Key('storage-content-filter'),
                            controller: _filter,
                            autocorrect: false,
                            enableSuggestions: false,
                            enableIMEPersonalizedLearning: false,
                            maxLength: 160,
                            textInputAction: TextInputAction.search,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Filter loaded names',
                              prefixIcon: const Icon(Icons.search_rounded),
                              counterText: '',
                              suffixIcon: _filter.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear filter',
                                      onPressed: () => setState(_filter.clear),
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (entries.isEmpty)
                          MessageCard(
                            text: partial
                                ? 'No readable entries.'
                                : widget.installer
                                ? 'No media of this type returned.'
                                : 'No visible volumes of this type returned.',
                          ),
                        if (entries.isNotEmpty && matches.isEmpty)
                          const MessageCard(
                            text: 'No matches in loaded results.',
                          ),
                        if (!widget.installer && matches.isNotEmpty)
                          const Text('Reported sizes are not used space.'),
                        if (partial)
                          const Text(
                            'Partial list: some entries were invalid, ambiguous or beyond the display limit.',
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            if (matches.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.builder(
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final file = matches[index];
                    return BackupLedgerRow(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 16,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              file.name,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              '${widget.installer ? 'Size' : 'Reported size'}: ${file.sizeBytes == null ? 'Not reported' : formatBytes(file.sizeBytes)}',
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
