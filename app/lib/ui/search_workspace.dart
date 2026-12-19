// An explicit list of local navigation destinations. Query text is never
// parsed as a route, command, profile name or server address.
enum SearchWorkspace {
  guests('Browse guests', ['browse', 'guests', 'inventory']),
  tasks('Task history', ['tasks', 'task log', 'history']),
  incidents('Incident center', ['incidents', 'alerts']),
  settings('App settings', ['settings', 'preferences']),
  connections('Connections', ['connections', 'profiles', 'servers']);

  const SearchWorkspace(this.label, this.aliases);
  final String label;
  final List<String> aliases;

  static List<SearchWorkspace> matches(String input) {
    final query = input.trim().toLowerCase();
    if (query.isEmpty || query.length > 32) return const [];
    return [
      for (final item in values)
        if (item.label.toLowerCase().contains(query) ||
            item.aliases.any((word) => word.contains(query)))
          item,
    ];
  }
}
