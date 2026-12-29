import 'package:flutter/material.dart';

import '../view/theme/app_tokens.dart';
import 'pre_login_field_surface.dart';

class PasswordFormField extends StatefulWidget {
  const PasswordFormField({
    super.key,
    required this.controller,
    required this.label,
    required this.validator,
    required this.enabled,
    this.onSubmitted,
    this.autofillHints,
    this.onChanged,
    this.helperText,
    this.focusNode,
    this.showPrefixIcon = true,
    this.preLoginMotion = false,
  });
  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String> validator;
  final bool enabled;
  final ValueChanged<String>? onSubmitted;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final String? helperText;
  final FocusNode? focusNode;
  final bool showPrefixIcon;
  final bool preLoginMotion;

  @override
  State<PasswordFormField> createState() => _PasswordFormFieldState();
}

class _PasswordFormFieldState extends State<PasswordFormField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      key: widget.preLoginMotion ? ValueKey(_hidden) : null,
    );
    final duration = AppMotion.duration(context, AppMotion.fast);
    final field = TextFormField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      readOnly: !widget.enabled,
      obscureText: _hidden,
      autofillHints: widget.autofillHints,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: widget.onSubmitted == null
          ? TextInputAction.next
          : TextInputAction.done,
      decoration: InputDecoration(
        labelText: widget.label,
        helperText: widget.helperText,
        prefixIcon: widget.showPrefixIcon
            ? const Icon(Icons.lock_outline_rounded)
            : null,
        suffixIcon: IconButton(
          tooltip: _hidden
              ? 'Show ${widget.label.toLowerCase()}'
              : 'Hide ${widget.label.toLowerCase()}',
          onPressed: widget.enabled
              ? () => setState(() => _hidden = !_hidden)
              : null,
          icon: widget.preLoginMotion && duration != Duration.zero
              ? ExcludeSemantics(
                  child: AnimatedSwitcher(
                    duration: duration,
                    switchInCurve: AppMotion.easeOut,
                    child: icon,
                  ),
                )
              : icon,
        ),
      ),
      validator: widget.validator,
      onFieldSubmitted: widget.onSubmitted,
      onChanged: widget.onChanged,
    );
    return widget.preLoginMotion ? PreLoginFieldSurface(child: field) : field;
  }
}
