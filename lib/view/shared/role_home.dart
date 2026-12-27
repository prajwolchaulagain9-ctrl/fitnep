import 'package:flutter/material.dart';

import '../../model/shared/nepal_time.dart';
import '../../widgets/ui/fitnep_ui.dart';

/// The frame of every role's Home: the shared top bar, the role's bottom
/// tabs, pull to refresh and one centred, scrolling column. A second tap on
/// the Home tab scrolls back to the top.
class RoleHomeScaffold extends StatefulWidget {
  const RoleHomeScaffold({
    required this.appBar,
    required this.tabBar,
    required this.onRefresh,
    required this.children,
    super.key,
  });

  /// A `RoleDashboardAppBar`.
  final PreferredSizeWidget appBar;

  /// The role's bottom bar; pass the callback on as `onReselect`.
  final Widget Function(VoidCallback onReselect) tabBar;
  final RefreshCallback onRefresh;
  final List<Widget> children;

  @override
  State<RoleHomeScaffold> createState() => _RoleHomeScaffoldState();
}

class _RoleHomeScaffoldState extends State<RoleHomeScaffold> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(0);
    } else {
      _scrollController.animateTo(
        0,
        duration: AppMotion.medium,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.appBar,
    bottomNavigationBar: widget.tabBar(_scrollToTop),
    body: FitPageList(
      controller: _scrollController,
      onRefresh: widget.onRefresh,
      children: widget.children,
    ),
  );
}

/// The greeting for the time of day in Nepal at [instant], whatever time zone
/// the phone uses.
String nepalGreeting(DateTime instant) =>
    switch (nepalWallClock(instant).hour) {
      >= 5 && < 12 => 'Good morning',
      >= 12 && < 17 => 'Good afternoon',
      >= 17 && < 21 => 'Good evening',
      _ => 'Good night',
    };

/// The compact greeting at the top of every role's Home.
///
/// It has no timer: the time is read again when the app is resumed and when
/// the person comes back to Home from another page.
class RoleGreeting extends StatefulWidget {
  const RoleGreeting({
    required this.name,
    required this.greetingKey,
    this.now = DateTime.now,
    super.key,
  });

  /// The person's first name, or null while it is unknown.
  final String? name;
  final Key greetingKey;

  /// The current time; tests replace it.
  final DateTime Function() now;

  @override
  State<RoleGreeting> createState() => _RoleGreetingState();
}

class _RoleGreetingState extends State<RoleGreeting> {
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
    final time = nepalGreeting(widget.now());
    final greeting = widget.name == null ? time : '$time, ${widget.name}';
    return GradientHeader(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Text(
        '👋 $greeting',
        // The wave is decoration; screen readers read the greeting only.
        semanticsLabel: greeting,
        key: widget.greetingKey,
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );
  }
}
