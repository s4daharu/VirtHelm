/// Only these three previews move. No connection data enters the layout.
enum HomePreviewSection {
  nodes('Nodes'),
  workloads('Workloads'),
  storage('Storage');

  const HomePreviewSection(this.label);
  final String label;
}

enum HomePreviewOrder {
  nodesWorkloadsStorage([
    HomePreviewSection.nodes,
    HomePreviewSection.workloads,
    HomePreviewSection.storage,
  ]),
  nodesStorageWorkloads([
    HomePreviewSection.nodes,
    HomePreviewSection.storage,
    HomePreviewSection.workloads,
  ]),
  workloadsNodesStorage([
    HomePreviewSection.workloads,
    HomePreviewSection.nodes,
    HomePreviewSection.storage,
  ]),
  workloadsStorageNodes([
    HomePreviewSection.workloads,
    HomePreviewSection.storage,
    HomePreviewSection.nodes,
  ]),
  storageNodesWorkloads([
    HomePreviewSection.storage,
    HomePreviewSection.nodes,
    HomePreviewSection.workloads,
  ]),
  storageWorkloadsNodes([
    HomePreviewSection.storage,
    HomePreviewSection.workloads,
    HomePreviewSection.nodes,
  ]);

  const HomePreviewOrder(this.sections);
  final List<HomePreviewSection> sections;
  static const standard = nodesWorkloadsStorage;

  static HomePreviewOrder decode(Object? raw) {
    if (raw is String && raw.length <= 32) {
      for (final order in values) {
        if (order.name == raw) return order;
      }
    }
    return standard;
  }

  HomePreviewOrder move(HomePreviewSection section, int offset) {
    final from = sections.indexOf(section);
    final to = from + offset;
    if (offset.abs() != 1 || to < 0 || to >= sections.length) return this;
    return values.singleWhere(
      (order) =>
          order.sections[to] == section && order.sections[from] == sections[to],
    );
  }
}

typedef HomeLayoutScope = ({
  Object revision,
  int foregroundEpoch,
  Object owner,
});
