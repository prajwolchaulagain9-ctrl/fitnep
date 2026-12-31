import 'package:flutter/material.dart';

import '../../shared/widgets/app_page.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import 'auth_hero.dart';

void revealAuthField(BuildContext? target) {
  if (target == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!target.mounted) return;
    Scrollable.ensureVisible(
      target,
      alignment: .12,
      duration: AppMotion.duration(target, AppMotion.medium),
      curve: AppMotion.easeOut,
    );
  });
}

class AuthPage extends StatelessWidget {
  const AuthPage({
    required this.child,
    this.compact = false,
    this.showBackButton = true,
    this.enterHeader = false,
    this.transition = kAlwaysCompleteAnimation,
    super.key,
  });

  final Widget child;
  final bool compact;
  final bool showBackButton;
  final bool enterHeader;
  final Animation<double> transition;

  @override
  Widget build(BuildContext context) => AppPage(
    alignment: Alignment.topCenter,
    padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthHero(
          compact: compact,
          showBackButton: showBackButton,
          enter: enterHeader,
          transition: transition,
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? AppSpacing.xxl : AppSpacing.xl,
          ),
          child: child,
        ),
      ],
    ),
  );
}

class AuthHeading extends StatelessWidget {
  const AuthHeading({
    required this.title,
    required this.description,
    super.key,
  });

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.xxs,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Text(
          description,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
      ],
    );
  }
}
