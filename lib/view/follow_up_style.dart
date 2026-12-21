import 'package:flutter/material.dart';

/// Keep task accents local so the rest of FitNep retains its brand theme.
class FollowUpStyle {
  FollowUpStyle(BuildContext context) : theme = Theme.of(context);
  final ThemeData theme;
  bool get dark => theme.brightness == Brightness.dark;
  Color get violet => dark ? const Color(0xffc7b6ff) : const Color(0xff6041ba);
  Color get teal => dark ? const Color(0xff70dfcf) : const Color(0xff00685f);
  Color get amber => dark ? const Color(0xffffce82) : const Color(0xff925000);
  Color get coral => dark ? const Color(0xffffaaa0) : const Color(0xffb62d39);
  Color wash(Color ink, [double amount = .1]) => Color.alphaBlend(
    ink.withValues(alpha: amount),
    theme.colorScheme.surface,
  );
  ButtonStyle action({bool tonal = false}) => FilledButton.styleFrom(
    backgroundColor: tonal ? wash(violet, .14) : violet,
    foregroundColor: tonal
        ? violet
        : dark
        ? const Color(0xff281551)
        : Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
    minimumSize: const Size(0, 52),
  );
  InputDecoration field(String hint) {
    OutlineInputBorder edge(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(15),
      borderSide: BorderSide(color: color, width: width),
    );
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: wash(violet, .045),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      enabledBorder: edge(wash(violet, .32), 1),
      focusedBorder: edge(violet, 2),
      errorMaxLines: 2,
    );
  }
}
