import 'package:flutter/material.dart';

class InfrastructureDetailFrame extends StatelessWidget {
  const InfrastructureDetailFrame({
    super.key,
    required this.title,
    required this.kind,
    required this.sections,
    required this.pages,
    required this.refresh,
  }) : assert(sections.length == pages.length);

  final String title;
  final String kind;
  final List<(Key, String)> sections;
  final List<Widget> pages;
  final VoidCallback refresh;

  @override
  Widget build(BuildContext context) {
    final labelSize = MediaQuery.textScalerOf(context).scale(14);
    final compact =
        labelSize >= 23 ||
        (MediaQuery.sizeOf(context).width < 350 && labelSize >= 19);
    return DefaultTabController(
      length: sections.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (compact)
              _InfrastructureSectionMenu(kind: kind, sections: sections),
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Refresh',
              onPressed: refresh,
            ),
          ],
          bottom: TabBar(
            isScrollable: compact,
            tabAlignment: compact ? TabAlignment.start : TabAlignment.fill,
            tabs: [
              for (final (key, label) in sections) Tab(key: key, text: label),
            ],
          ),
        ),
        body: TabBarView(children: pages),
      ),
    );
  }
}

class _InfrastructureSectionMenu extends StatelessWidget {
  const _InfrastructureSectionMenu({
    required this.kind,
    required this.sections,
  });

  final String kind;
  final List<(Key, String)> sections;

  @override
  Widget build(BuildContext context) {
    final controller = DefaultTabController.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => PopupMenuButton<int>(
        key: ValueKey('$kind-section-menu'),
        icon: const Icon(Icons.list_alt_rounded),
        tooltip: '${kind == 'node' ? 'Node' : 'Storage'} sections',
        initialValue: controller.index,
        onSelected: controller.animateTo,
        itemBuilder: (context) => [
          for (final (index, (_, title)) in sections.indexed)
            CheckedPopupMenuItem<int>(
              key: ValueKey('$kind-section-$index'),
              value: index,
              checked: controller.index == index,
              child: Text(title),
            ),
        ],
      ),
    );
  }
}
