import 'package:flutter/material.dart';

/// A ruled entry in the settings and connection directory. No ink, gestures,
/// or merging of semantics here: each control keeps its own hit target.
class SettingsRule extends StatelessWidget {
  const SettingsRule({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: child,
  );
}

/// Section marker, with an optional visual folio for the settings index.
class SettingsCaption extends StatelessWidget {
  const SettingsCaption(this.title, {super.key, this.folio});
  final String title;
  final String? folio;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          if (folio != null) ...[
            ExcludeSemantics(
              child: Text(
                folio!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.secondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
