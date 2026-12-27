import 'package:flutter/material.dart';

import '../../widgets/ui/fitnep_ui.dart';
import '../../widgets/wellness_illustration.dart';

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

/// The welcome panel at the top of the staff, dietitian and admin Home. The
/// client Home has its own compact `ClientGreeting`.
class RoleGreeting extends StatelessWidget {
  const RoleGreeting({
    required this.name,
    required this.title,
    required this.message,
    required this.greetingKey,
    this.scene = WellnessScene.care,
    super.key,
  });

  /// The user's first name, or null while it is unknown.
  final String? name;

  /// Names the workspace, for example "Business overview".
  final String title;

  /// One sentence about what the user finds here.
  final String message;
  final Key greetingKey;
  final WellnessScene scene;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return GradientHeader(
      child: Row(
        spacing: AppSpacing.sm,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name == null ? 'Hello' : 'Hello, $name',
                  key: greetingKey,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.hairline),
                Text(title, style: theme.textTheme.headlineMedium),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          WellnessIllustration(scene: scene, size: 72),
        ],
      ),
    );
  }
}
