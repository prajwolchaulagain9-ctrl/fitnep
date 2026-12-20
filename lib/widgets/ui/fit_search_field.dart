import 'package:flutter/material.dart';

/// The search box above a list or in a picker.
///
/// [label] says what is searched ("Search foods"). With [onClear] a "Clear
/// search" button appears while there is text; the caller only has to
/// search again, the field is already empty.
class FitSearchField extends StatefulWidget {
  const FitSearchField({
    required this.label,
    this.hint,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    super.key,
  });

  final String label;

  /// Examples or other words that match, shown while the field is empty.
  final String? hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;

  @override
  State<FitSearchField> createState() => _FitSearchFieldState();
}

class _FitSearchFieldState extends State<FitSearchField> {
  TextEditingController? _own;

  TextEditingController get _controller =>
      widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _controller,
    builder: (context, value, _) => TextField(
      controller: _controller,
      maxLength: 120,
      textInputAction: TextInputAction.search,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        counterText: '',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: widget.onClear == null || value.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  _controller.clear();
                  widget.onClear!();
                },
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    ),
  );
}
