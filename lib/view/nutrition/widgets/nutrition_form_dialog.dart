import 'package:flutter/material.dart';

class NutritionFormDialog extends StatelessWidget {
  const NutritionFormDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });

  static const inset = EdgeInsets.symmetric(horizontal: 16, vertical: 20);
  static const horizontalPadding = 20.0;
  static const maxWidth = 480.0;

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
              spacing: 8,
              overflowSpacing: 8,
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
                      20,
                      horizontalPadding,
                      16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 16,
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
                      20,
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
