import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../model/support_chat/support_chat_message.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The surface of a quote or file inside a message. In dark mode it is the
/// page background in the person's own blue bubble, where the featured surface
/// would blend in.
Color supportChatPanelColor(BuildContext context, {required bool inOwnBubble}) {
  final theme = Theme.of(context);
  return inOwnBubble && theme.brightness == Brightness.dark
      ? theme.colorScheme.surface
      : theme.colorScheme.surfaceContainerHigh;
}

class SupportChatQuote extends StatelessWidget {
  const SupportChatQuote({
    required this.quote,
    this.inOwnBubble = false,
    this.onClear,
    super.key,
  });

  final SupportChatReplyQuote quote;
  final bool inOwnBubble;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ClipRRect(
      borderRadius: AppRadius.small,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: supportChatPanelColor(context, inOwnBubble: inOwnBubble),
          border: BorderDirectional(
            start: BorderSide(
              color: colors.primary,
              width: AppSpacing.hairline,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.xs,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      quote.senderName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                    Text(
                      quote.excerpt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (onClear != null)
                IconButton(
                  tooltip: 'Cancel reply',
                  onPressed: onClear,
                  icon: const Icon(Icons.close_rounded),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Drag a message toward the other side of the chat to reply. The screen
/// reader action offers the same behavior without requiring the gesture.
class SupportChatSwipeReply extends StatefulWidget {
  const SupportChatSwipeReply({
    required this.onReply,
    required this.child,
    super.key,
  });

  final VoidCallback onReply;
  final Widget child;

  @override
  State<SupportChatSwipeReply> createState() => _SupportChatSwipeReplyState();
}

class _SupportChatSwipeReplyState extends State<SupportChatSwipeReply> {
  static const _threshold = 56.0;
  static const _maxDistance = 72.0;
  int? _pointer;
  Offset _start = Offset.zero;
  Duration _startedAt = Duration.zero;
  double _distance = 0;

  void _startSwipe(PointerDownEvent event) {
    if (_pointer != null || event.kind != PointerDeviceKind.touch) return;
    _pointer = event.pointer;
    _start = event.position;
    _startedAt = event.timeStamp;
  }

  void _move(PointerMoveEvent event, int direction) {
    if (_pointer != event.pointer) return;
    final displacement = event.position - _start;
    final horizontal = displacement.dx * direction;
    if (_distance == 0) {
      // Let vertical scrolling and the long-press menu keep their gestures.
      if (displacement.dy.abs() >= 12 ||
          event.timeStamp - _startedAt >= kLongPressTimeout ||
          horizontal <= -12) {
        _pointer = null;
        return;
      }
      if (horizontal < 12) return;
    }
    setState(() => _distance = horizontal.clamp(0.0, _maxDistance));
  }

  void _finish(PointerEvent event, {required bool complete}) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    final reply = complete && _distance >= _threshold;
    if (_distance != 0) setState(() => _distance = 0);
    if (reply) widget.onReply();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    return Semantics(
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Reply'): widget.onReply,
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _startSwipe,
        onPointerMove: (event) => _move(event, direction),
        onPointerUp: (event) => _finish(event, complete: true),
        onPointerCancel: (event) => _finish(event, complete: false),
        child: Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            if (_distance >= AppSpacing.xxxl)
              Icon(
                Icons.reply_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
            Transform.translate(
              offset: Offset(_distance * direction, 0),
              child: widget.child,
            ),
          ],
        ),
      ),
    );
  }
}
