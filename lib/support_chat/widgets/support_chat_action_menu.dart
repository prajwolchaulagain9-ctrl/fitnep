import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// The same rounded, anchored surface for message and conversation actions.
Future<T?> showSupportChatActionMenu<T>(
  BuildContext context, {
  required String label,
  required List<PopupMenuEntry<T>> items,
  Offset? anchor,
}) {
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
  final target = context.findRenderObject() as RenderBox;
  final bounds = anchor == null
      ? target.localToGlobal(Offset.zero, ancestor: overlay) & target.size
      : overlay.globalToLocal(anchor) & const Size(1, 1);
  final colors = Theme.of(context).colorScheme;
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromSize(bounds, overlay.size),
    semanticLabel: label,
    color: colors.surfaceContainerHigh,
    surfaceTintColor: Colors.transparent,
    elevation: 6,
    shape: RoundedRectangleBorder(
      borderRadius: AppRadius.card,
      side: BorderSide(color: colors.outlineVariant),
    ),
    constraints: BoxConstraints(
      maxWidth: (overlay.size.width - 32).clamp(0, 280).toDouble(),
    ),
    items: items,
  );
}

PopupMenuItem<T> supportChatAction<T>(
  BuildContext context,
  T value,
  String label,
  IconData icon, {
  bool destructive = false,
}) {
  final colors = Theme.of(context).colorScheme;
  final foreground = destructive ? colors.error : colors.onSurface;
  return PopupMenuItem<T>(
    value: value,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.md,
        children: [
          Icon(icon, size: AppSizes.icon, color: foreground),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: foreground),
            ),
          ),
        ],
      ),
    ),
  );
}
