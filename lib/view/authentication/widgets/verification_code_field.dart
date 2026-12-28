import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../widgets/ui/fitnep_ui.dart';

class VerificationCodeField extends StatefulWidget {
  const VerificationCodeField({
    required this.controller,
    required this.readOnly,
    required this.hasError,
    required this.incorrectAttempts,
    required this.onChanged,
    required this.onSubmitted,
    super.key,
  });

  static const length = 6;

  final TextEditingController controller;
  final bool readOnly;
  final bool hasError;
  final int incorrectAttempts;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  @override
  State<VerificationCodeField> createState() => _VerificationCodeFieldState();
}

class _VerificationCodeFieldState extends State<VerificationCodeField>
    with SingleTickerProviderStateMixin {
  final _focus = FocusNode();
  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  static final _formatters = [
    FilteringTextInputFormatter.digitsOnly,
    TextInputFormatter.withFunction((oldValue, newValue) {
      final selection = oldValue.selection;
      if (!selection.isValid ||
          newValue.text.length <= VerificationCodeField.length) {
        return newValue;
      }
      // A complete code pasted into a partial entry replaces the whole entry.
      final before = selection.textBefore(oldValue.text);
      final after = selection.textAfter(oldValue.text);
      if (newValue.text.length - before.length - after.length ==
              VerificationCodeField.length &&
          newValue.text.startsWith(before) &&
          newValue.text.endsWith(after)) {
        return TextEditingValue(
          text: newValue.text.substring(
            before.length,
            newValue.text.length - after.length,
          ),
          selection: const TextSelection.collapsed(
            offset: VerificationCodeField.length,
          ),
        );
      }
      return newValue;
    }),
  ];

  @override
  void didUpdateWidget(VerificationCodeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.incorrectAttempts != oldWidget.incorrectAttempts &&
        !MediaQuery.disableAnimationsOf(context)) {
      _shake.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final digitSize = MediaQuery.textScalerOf(context)
        .scale(26)
        .clamp(26.0, 44.0);
    final theme = Theme.of(context);
    final digitStyle = theme.textTheme.titleLarge!.copyWith(
      fontSize: digitSize,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
      letterSpacing: 0,
      color: theme.colorScheme.onSurface,
    );
    final digitWidth = TextPainter.computeWidth(
      text: TextSpan(text: '0', style: digitStyle),
      textDirection: TextDirection.ltr,
    );
    final height = math.max(58.0, digitSize * 1.4);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 336),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final step = constraints.maxWidth / VerificationCodeField.length;
            final gap = step < 50 ? AppSpacing.xs : AppSpacing.sm;
            return AnimatedBuilder(
              animation: _shake,
              builder: (context, child) {
                final progress = _shake.value;
                return Transform.translate(
                  offset: Offset(
                    reduceMotion
                        ? 0
                        : math.sin(progress * 4 * math.pi) * (1 - progress) * 5,
                    0,
                  ),
                  child: child,
                );
              },
              child: SizedBox(
                width: constraints.maxWidth,
                height: height,
                child: MediaQuery.withNoTextScaling(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeSemantics(
                        child: ListenableBuilder(
                          listenable: Listenable.merge([
                            widget.controller,
                            _focus,
                          ]),
                          builder: (context, _) {
                            final value = widget.controller.value;
                            final active = value.selection.extentOffset.clamp(
                              0,
                              VerificationCodeField.length - 1,
                            );
                            return Row(
                              textDirection: TextDirection.ltr,
                              children: [
                                for (
                                  var i = 0;
                                  i < VerificationCodeField.length;
                                  i++
                                )
                                  Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: gap / 2,
                                    ),
                                    child: _DigitBox(
                                      width: step - gap,
                                      digit: i < value.text.length
                                          ? value.text[i]
                                          : '',
                                      active: _focus.hasFocus && i == active,
                                      hasError: widget.hasError,
                                      style: digitStyle,
                                      duration: reduceMotion
                                          ? Duration.zero
                                          : AppMotion.fast,
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                      Semantics(
                        label: 'Verification code',
                        child: TextFormField(
                          controller: widget.controller,
                          focusNode: _focus,
                          readOnly: widget.readOnly,
                          textDirection: TextDirection.ltr,
                          textAlignVertical: TextAlignVertical.center,
                          // Match the visual box spacing so Flutter's caret,
                          // selection handles and paste menu work across the row.
                          style: digitStyle.copyWith(
                            color: Colors.transparent,
                            letterSpacing: step - digitWidth,
                          ),
                          decoration: const InputDecoration(
                            filled: false,
                            isDense: true,
                            counterText: '',
                            contentPadding: EdgeInsets.zero,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          maxLength: VerificationCodeField.length,
                          maxLengthEnforcement: MaxLengthEnforcement.enforced,
                          autocorrect: false,
                          enableSuggestions: false,
                          inputFormatters: _formatters,
                          onChanged: widget.onChanged,
                          onFieldSubmitted: widget.onSubmitted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DigitBox extends StatelessWidget {
  const _DigitBox({
    required this.width,
    required this.digit,
    required this.active,
    required this.hasError,
    required this.style,
    required this.duration,
  });

  final double width;
  final String digit;
  final bool active;
  final bool hasError;
  final TextStyle style;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: duration,
      width: width,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: hasError
            ? colors.error.withValues(alpha: .05)
            : digit.isEmpty
            ? colors.surface
            : colors.primary.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: hasError
              ? colors.error
              : active
              ? colors.primary
              : colors.outlineVariant,
          width: active ? 2 : 1,
        ),
      ),
      child: AnimatedSwitcher(
        duration: duration,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: .9, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: Text(digit, key: ValueKey(digit), style: style),
      ),
    );
  }
}
