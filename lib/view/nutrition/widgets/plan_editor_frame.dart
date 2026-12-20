import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../authorization/widgets/diet_plan_client_context.dart';

/// The frame of the full-screen plan editors: the editor, what the plan must
/// respect from the client's intake, and a bar with the save button that
/// stays at the bottom.
///
/// The intake sits beside the editor on a tablet. On a phone the editor
/// places it among its own fields. While [saving] nothing can be changed and
/// the page cannot be closed.
class PlanEditorFrame extends StatelessWidget {
  const PlanEditorFrame({
    required this.title,
    required this.saving,
    required this.editor,
    required this.buttons,
    this.client,
    this.actions = const [],
    this.error,
    this.errorKey,
    super.key,
  });

  final String title;
  final List<Widget> actions;
  final bool saving;

  /// Builds the scrolling editor, with the client's intake to place in it on
  /// a phone. That is null on a wide screen and when there is no [client].
  final Widget Function(Widget? clientContext) editor;

  /// Whose plan this is, and who is reading the intake. Null for a template.
  final ({String clientId, String viewerId})? client;

  /// The save button last, after any secondary button.
  final List<Widget> buttons;

  /// Why the last save was refused.
  final String? error;
  final Key? errorKey;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: Scaffold(
      appBar: FitAppBar(title: title, actions: actions),
      body: FitPageBody(
        maxWidth: AppLayout.editorWidth,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= AppLayout.twoPaneBreakpoint;
            final clientContext = switch (client) {
              null => null,
              (:final clientId, :final viewerId) => DietPlanClientContext(
                clientId: clientId,
                viewerId: viewerId,
                collapsible: !wide,
              ),
            };
            return IgnorePointer(
              ignoring: saving,
              child: wide && clientContext != null
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: editor(null)),
                        SizedBox(
                          width: AppLayout.sidePaneWidth,
                          child: SingleChildScrollView(
                            padding: AppLayout.pagePadding.copyWith(left: 0),
                            child: clientContext,
                          ),
                        ),
                      ],
                    )
                  : editor(clientContext),
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.sm,
            children: [
              if (saving) const LinearProgressIndicator(),
              if (error case final error?) FitErrorText(error, key: errorKey),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: buttons,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
