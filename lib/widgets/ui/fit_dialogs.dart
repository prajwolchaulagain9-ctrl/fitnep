import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_tone.dart';

/// Asks the user to confirm one action. Returns true only when they tapped
/// the confirm button; Cancel, Back and a tap outside all return false.
///
/// The question goes in [title] and what happens next in [message] (or in
/// [content] when it needs more than one paragraph). [confirmLabel] names
/// the action ("Publish", not "OK"). Use [destructive] when something is
/// removed or switched off.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? message,
  Widget? content,
  String cancelLabel = 'Cancel',
  bool destructive = false,
  Key? dialogKey,
  Key? cancelKey,
  Key? confirmKey,
}) async {
  assert(message == null || content == null);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: dialogKey,
      scrollable: true,
      title: Text(title),
      content: content ?? (message == null ? null : Text(message)),
      actions: [
        TextButton(
          key: cancelKey,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          key: confirmKey,
          style: destructive ? destructiveButtonStyle(context) : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Explains something in a dialog with one button: why an action is not
/// possible, or a text the user opened on purpose. A question with two
/// answers is [confirmAction]; a short result is a message at the bottom of
/// the screen.
Future<void> explainInDialog(
  BuildContext context, {
  required String title,
  required String message,
  String buttonLabel = 'OK',
  Key? dialogKey,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    key: dialogKey,
    scrollable: true,
    title: Text(title),
    content: Text(message),
    actions: [
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(buttonLabel),
      ),
    ],
  ),
);

/// The style of a `FilledButton` that removes something or switches it off.
ButtonStyle destructiveButtonStyle(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    backgroundColor: colors.error,
    foregroundColor: colors.onError,
  );
}

/// Opens a bottom sheet with the shared shape, drag handle and width.
///
/// The sheet stays inside the safe area and can grow to the full height, so
/// its content must scroll: use [FitSheetBody]. Pass false for [dismissible]
/// while leaving would lose work (an upload, for example); the sheet then
/// has no handle and needs its own Close button.
Future<T?> showFitSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
  bool? showDragHandle,
  double maxWidth = AppLayout.sheetWidth,
  ShapeBorder? shape,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  isDismissible: dismissible,
  enableDrag: dismissible,
  showDragHandle: showDragHandle ?? dismissible,
  shape: shape,
  constraints: BoxConstraints(maxWidth: maxWidth),
  builder: dismissible
      ? builder
      // The room the drag handle would take.
      : (context) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.lg),
          child: builder(context),
        ),
);

/// The content of a bottom sheet: a title, scrolling [children] and room for
/// the keyboard and the home indicator.
class FitSheetBody extends StatelessWidget {
  const FitSheetBody({
    required this.children,
    this.title,
    this.trailing,
    this.footer,
    super.key,
  });

  final String? title;

  /// Next to the title, for example "Clear all" or a Close button.
  final Widget? trailing;
  final List<Widget> children;

  /// Stays visible under the scrolling content: the sheet's main button,
  /// when the content can get long.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    const side = AppSpacing.xxl;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  side,
                  0,
                  side,
                  footer == null ? side : AppSpacing.sm,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (title case final title?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: Row(
                          spacing: AppSpacing.sm,
                          children: [
                            Expanded(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                            ),
                            ?trailing,
                          ],
                        ),
                      ),
                    ...children,
                  ],
                ),
              ),
            ),
            if (footer case final footer?)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  side,
                  AppSpacing.sm,
                  side,
                  side,
                ),
                child: footer,
              ),
          ],
        ),
      ),
    );
  }
}

/// Short messages at the bottom of the screen.
extension FitMessages on ScaffoldMessengerState {
  /// Shows [message] in the shared snack bar and replaces the previous one,
  /// so messages never queue up behind each other.
  ///
  /// With [tone] success or danger the message gets an icon. Keep it to one
  /// sentence; something the user must read stays on the page as a
  /// `FitNotice`.
  void showMessage(String message, {FitTone? tone, SnackBarAction? action}) {
    final icon = switch (tone) {
      FitTone.success => Icons.check_circle_outline_rounded,
      FitTone.danger || FitTone.warning => Icons.error_outline_rounded,
      FitTone.info ||
      FitTone.brand ||
      FitTone.review => Icons.info_outline_rounded,
      FitTone.neutral || null => null,
    };
    hideCurrentSnackBar();
    showSnackBar(
      SnackBar(
        action: action,
        // Long enough to reach the action, but it never stays for good.
        duration: Duration(seconds: action == null ? 4 : 5),
        persist: false,
        content: icon == null
            ? Text(message)
            : Row(
                spacing: AppSpacing.md,
                children: [
                  Icon(
                    icon,
                    size: AppSizes.icon,
                    color: Theme.of(context).colorScheme.onInverseSurface,
                  ),
                  Expanded(child: Text(message)),
                ],
              ),
      ),
    );
  }
}
