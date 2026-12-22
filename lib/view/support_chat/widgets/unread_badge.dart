import 'package:flutter/material.dart';

/// Indicates that the latest client message still needs to be seen.
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Unread message',
    child: Tooltip(
      message: 'Unread message',
      excludeFromSemantics: true,
      child: Badge(backgroundColor: Theme.of(context).colorScheme.tertiary),
    ),
  );
}
