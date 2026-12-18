import 'package:flutter/material.dart';

import 'components.dart';

/// Separates adjacent reported records without boxing each one in a card.
/// The Ink surface also keeps the row's existing tap feedback visible.
class BackupLedgerRow extends StatelessWidget {
  const BackupLedgerRow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Ink(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: child,
    ),
  );
}

/// A compact masthead leaves filters and navigation in reach at enlarged text
/// sizes. Both layouts expose the same section name and evidence boundary.
class BackupBriefLead extends StatelessWidget {
  const BackupBriefLead({
    super.key,
    required this.icon,
    required this.eyebrow,
    required this.title,
    required this.description,
  });
  final IconData icon;
  final String eyebrow;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(16) < 24) {
      return WorkspaceIntro(
        icon: icon,
        eyebrow: eyebrow,
        title: title,
        description: description,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(title: title, trailing: eyebrow),
        const SizedBox(height: 6),
        Text(description),
        const Divider(height: 12),
      ],
    );
  }
}
