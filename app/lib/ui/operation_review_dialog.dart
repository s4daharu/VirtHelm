import 'package:flutter/material.dart';

/// Keeps operation headings in the same scroll area as the review details,
/// so large text and the keyboard cannot squeeze the content to zero height.
class OperationReviewDialog extends StatelessWidget {
  const OperationReviewDialog({
    super.key,
    required this.title,
    required this.children,
    required this.actions,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
    titleTextStyle: Theme.of(context).textTheme.titleMedium,
    title: Text(title),
    contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
    actions: actions,
  );
}

/// A terminal, cancel-only state for an open operation review. Keep the
/// reason near the top and outside the previous form's scroll position.
class OperationReviewExpired extends StatelessWidget {
  const OperationReviewExpired({
    super.key,
    required this.reason,
    this.dismissLabel = 'Cancel',
  });

  final String reason;
  final String dismissLabel;

  @override
  Widget build(BuildContext context) => OperationReviewDialog(
    title: 'Confirmation expired',
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(dismissLabel),
      ),
    ],
    children: [Semantics(liveRegion: true, child: Text(reason))],
  );
}
