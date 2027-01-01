import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// The dialog of the food and plan forms: a title, scrolling fields and the
/// buttons, which stay visible while there is room for them.
class NutritionFormDialog extends StatelessWidget {
  const NutritionFormDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });

  static const inset = EdgeInsets.symmetric(
    horizontal: AppSpacing.lg,
    vertical: AppSpacing.xl,
  );
  static const horizontalPadding = AppSpacing.xl;
  static const maxWidth = AppLayout.formWidth;

  final String title;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: inset,
      constraints: const BoxConstraints(maxWidth: maxWidth),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: maxWidth,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final inlineActions =
                constraints.maxHeight <
                MediaQuery.textScalerOf(context).scale(16) * 10;
            final buttons = OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: AppSpacing.sm,
              overflowSpacing: AppSpacing.sm,
              overflowAlignment: OverflowBarAlignment.end,
              children: actions,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      horizontalPadding,
                      AppSpacing.xl,
                      horizontalPadding,
                      AppSpacing.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpacing.lg,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        content,
                        if (inlineActions) buttons,
                      ],
                    ),
                  ),
                ),
                if (!inlineActions)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      horizontalPadding,
                      0,
                      horizontalPadding,
                      AppSpacing.xl,
                    ),
                    child: buttons,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
