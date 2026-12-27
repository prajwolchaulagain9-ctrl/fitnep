import 'package:flutter/material.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The greeting for the time of day in Nepal at [instant], whatever time zone
/// the phone uses.
String nepalGreeting(DateTime instant) =>
    switch (nepalWallClock(instant).hour) {
      >= 5 && < 12 => 'Good morning',
      >= 12 && < 17 => 'Good afternoon',
      >= 17 && < 21 => 'Good evening',
      _ => 'Good night',
    };

/// The compact greeting at the top of the client Home.
///
/// It has no timer: the time is read again when the app is resumed and when
/// the client comes back to Home from another page.
class ClientGreeting extends StatefulWidget {
  const ClientGreeting({
    required this.name,
    this.now = DateTime.now,
    super.key,
  });

  /// The client's first name, or null while it is unknown.
  final String? name;

  /// The current time; tests replace it.
  final DateTime Function() now;

  @override
  State<ClientGreeting> createState() => _ClientGreetingState();
}

class _ClientGreetingState extends State<ClientGreeting> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => setState(() {}));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Changes when another page covers Home or is closed again, which builds
    // this greeting with the current time.
    TickerMode.valuesOf(context);
    final greeting = nepalGreeting(widget.now());
    return GradientHeader(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Text(
        widget.name == null ? greeting : '$greeting, ${widget.name}',
        key: const Key('client_home_greeting'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );
  }
}
