import 'package:flutter/material.dart';

/// Keeps the online and saved plan content aligned with the client tabs.
class ClientPlanContent extends StatelessWidget {
  const ClientPlanContent({required this.child, super.key});

  static const padding = EdgeInsets.fromLTRB(16, 8, 16, 24);

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: child,
      ),
    ),
  );
}
