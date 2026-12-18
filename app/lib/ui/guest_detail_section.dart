import 'package:flutter/material.dart';

/// A flat, full-width record on the guest and recovery pages. Keep the
/// original content in place so controls keep their semantics and hit areas.
class GuestDetailSection extends StatelessWidget {
  const GuestDetailSection({super.key, required this.child, this.color});

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: child,
  );
}
