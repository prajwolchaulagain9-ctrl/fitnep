import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// A person's initials in a circle. FitNep stores no profile photos, so this
/// is the only avatar in the app.
///
/// It is decoration: the name is always written next to it, and screen
/// readers skip the initials.
class FitAvatar extends StatelessWidget {
  const FitAvatar({
    required this.name,
    this.initials,
    this.size = AppSizes.badge,
    super.key,
  });

  final String name;

  /// Replaces the initials taken from [name], for example to leave out a
  /// title such as "Dt.".
  final String? initials;

  /// [AppSizes.avatarSmall] in the top bar, [AppSizes.badge] in rows and
  /// [AppSizes.badgeLarge] in page headers.
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = size >= AppSizes.badgeLarge
        ? theme.textTheme.titleLarge
        : theme.textTheme.labelLarge;
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: colors.primaryContainer,
        child: Text(
          initials ?? accountInitials(name),
          // The circle does not grow with the text size.
          textScaler: TextScaler.noScaling,
          style: style?.copyWith(
            color: colors.onPrimaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Up to two initials from a name, or "?" when there is no name.
String accountInitials(String name) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final letters = words.take(2).map((word) => word[0].toUpperCase()).join();
  return letters.isEmpty ? '?' : letters;
}
