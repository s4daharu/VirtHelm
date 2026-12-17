import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import 'components.dart';
import 'theme.dart';

typedef InventoryBrowseSnapshot<T> = ({List<T> rows, Widget? evidence});

class InventoryBrowserPage<T> extends StatefulWidget {
  const InventoryBrowserPage({
    super.key,
    required this.controller,
    required this.profileId,
    required this.generation,
    required this.label,
    required this.resourceKey,
    required this.listHeading,
    required this.searchLabel,
    required this.noMatchHelp,
    required this.emptyTitle,
    required this.icon,
    required this.snapshot,
    required this.matches,
    required this.rowBuilder,
    this.intro,
    this.filterControl,
    this.includes,
  });

  final AppController controller;
  final String profileId;
  final int generation;
  final String label;
  final String resourceKey;
  final String listHeading;
  final String searchLabel;
  final String noMatchHelp;
  final String emptyTitle;
  final IconData icon;
  final InventoryBrowseSnapshot<T> Function() snapshot;
  final bool Function(T row, String normalizedQuery) matches;
  final Widget Function(BuildContext context, T row, bool Function() isCurrent)
  rowBuilder;
  final String? intro;
  final Widget? filterControl;
  final bool Function(T row)? includes;

  @override
  State<InventoryBrowserPage<T>> createState() =>
      _InventoryBrowserPageState<T>();
}

class _InventoryBrowserPageState<T> extends State<InventoryBrowserPage<T>> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';

  bool get _current =>
      mounted &&
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _updateQuery(String query) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _query = query);
  }

  void _clear() {
    _search.clear();
    _updateQuery('');
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      appBar: AppBar(title: Text(widget.label)),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          if (!_current) {
            return SafeArea(
              child: EmptyState(
                icon: widget.icon,
                title: '${widget.label} view expired',
                body:
                    'Return to Home and reopen ${widget.label} for the current connection.',
              ),
            );
          }

          final (:rows, :evidence) = widget.snapshot();
          final query = _query.trim().toLowerCase();
          final includes = widget.includes;
          final visible = query.isEmpty && includes == null
              ? rows
              : rows
                    .where(
                      (row) =>
                          (includes?.call(row) ?? true) &&
                          (query.isEmpty || widget.matches(row, query)),
                    )
                    .toList();
          return SafeArea(
            child: RefreshIndicator(
              onRefresh: () async {
                if (_current) await controller.refresh();
              },
              child: CustomScrollView(
                key: Key('${widget.resourceKey}-browser-list'),
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (widget.intro case final intro?) ...[
                            Text(intro),
                            const SizedBox(height: 12),
                          ],
                          if (evidence != null) ...[
                            evidence,
                            const SizedBox(height: 12),
                          ],
                          TextField(
                            key: Key('${widget.resourceKey}-browser-search'),
                            controller: _search,
                            autocorrect: false,
                            textInputAction: TextInputAction.search,
                            onChanged: _updateQuery,
                            decoration: InputDecoration(
                              labelText: widget.searchLabel,
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip:
                                          'Clear ${widget.resourceKey} search',
                                      onPressed: _clear,
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (widget.filterControl case final control?) ...[
                            control,
                            const SizedBox(height: 12),
                          ],
                          SectionHeading(
                            title: widget.listHeading,
                            trailing:
                                '${visible.length} OF ${rows.length} VISIBLE',
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (visible.isEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
                      sliver: SliverToBoxAdapter(
                        child: EmptyState(
                          icon: widget.icon,
                          title: rows.isEmpty
                              ? widget.emptyTitle
                              : 'No matching entries',
                          body: rows.isEmpty
                              ? 'Pull to refresh. Visibility depends on the connection and token permissions.'
                              : widget.noMatchHelp,
                          action: query.isEmpty
                              ? null
                              : TextButton(
                                  onPressed: _clear,
                                  child: const Text('Clear search'),
                                ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
                      sliver: SliverList.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, index) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: widget.rowBuilder(
                            context,
                            visible[index],
                            () =>
                                _current &&
                                _query.trim().toLowerCase() == query,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
