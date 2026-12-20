import 'package:flutter/material.dart';
import '../core/connection_site_groups.dart';
import '../core/models.dart';
import 'operation_review_dialog.dart';

/// Null means all sites; the empty string selects profiles without a label.
class ConnectionSiteFilter extends StatelessWidget {
  const ConnectionSiteFilter({
    super.key,
    required this.value,
    required this.groups,
    required this.onChanged,
    this.labelsAvailable = true,
  });
  final String? value;
  final List<String> groups;
  final bool labelsAvailable;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    if (!labelsAvailable) {
      // Keep the exact filter without presenting its old name as a current
      // assignment. Widening to all connections still needs an explicit tap.
      return value == null
          ? const SizedBox.shrink()
          : Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => onChanged(null),
                child: const Text('Clear site filter'),
              ),
            );
    }
    // Keep an explicitly selected site even when its last profile is removed:
    // never silently broaden a filtered list.
    final choices = {
      ...groups,
      if (value != null && value!.isNotEmpty) value!,
    }.toList()..sort();
    if (choices.isEmpty && value == null) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: PopupMenuButton<int>(
        key: const Key('site-group-filter'),
        tooltip: 'Filter by site group',
        onSelected: (i) => onChanged(
          i == 0
              ? null
              : i == 1
              ? ''
              : choices[i - 2],
        ),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 0, child: Text('All sites')),
          const PopupMenuItem(value: 1, child: Text('Ungrouped')),
          for (var i = 0; i < choices.length; i++)
            PopupMenuItem(value: i + 2, child: Text('Site: ${choices[i]}')),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Text(
            value == null
                ? 'Site filter: All sites'
                : value!.isEmpty
                ? 'Site filter: Ungrouped'
                : 'Site filter: ${value!}',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
      ),
    );
  }
}

class ConnectionSiteEditor extends StatefulWidget {
  const ConnectionSiteEditor({
    super.key,
    required this.profile,
    required this.initial,
    required this.groups,
  });
  final ConnectionProfile profile;
  final String? initial;
  final List<String> groups;
  @override
  State<ConnectionSiteEditor> createState() => _ConnectionSiteEditorState();
}

class _ConnectionSiteEditorState extends State<ConnectionSiteEditor> {
  late final field = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = field.text.trim(),
        valid = ConnectionSiteRoster.validLabel(value);
    return OperationReviewDialog(
      title: 'Edit site group',
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (widget.initial != null)
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Remove group label'),
          ),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, value) : null,
          child: const Text('Save group'),
        ),
      ],
      children: [
        Text(widget.profile.name),
        Text(widget.profile.endpoint),
        const SizedBox(height: 8),
        const Text('Local label only. This does not connect to the server.'),
        if (widget.groups.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: PopupMenuButton<String>(
              tooltip: 'Choose existing group',
              onSelected: (s) => setState(
                () => field.value = TextEditingValue(
                  text: s,
                  selection: TextSelection.collapsed(offset: s.length),
                ),
              ),
              itemBuilder: (_) => [
                for (final g in widget.groups)
                  PopupMenuItem(value: g, child: Text(g)),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Choose existing group'),
              ),
            ),
          ),
        TextField(
          key: const Key('site-group-input'),
          controller: field,
          maxLength: 40,
          decoration: InputDecoration(
            labelText: 'Site group',
            helperText: 'Use a location, customer or purpose.',
            errorText: value.isNotEmpty && !valid
                ? 'Use letters, numbers, spaces, dots, dashes or underscores.'
                : null,
            helperMaxLines: 3,
            errorMaxLines: 4,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }
}
