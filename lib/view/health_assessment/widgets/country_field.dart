import 'package:country_pickers/country.dart';
import 'package:country_pickers/country_pickers.dart';
import 'package:flutter/material.dart';

/// Country input with a searchable picker backed by the country_pickers
/// package. Typing still works, so a country missing from the list (or a
/// legacy saved value) is never blocking.
class IntakeCountryField extends StatelessWidget {
  const IntakeCountryField({
    super.key,
    required this.controller,
    required this.enabled,
    required this.onChanged,
    required this.validator,
  });

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onChanged;
  final String? Function() validator;

  Future<void> _pick(BuildContext context) async {
    final Country? picked = await showDialog<Country>(
      context: context,
      builder: (dialogContext) => CountryPickerDialog(
        titlePadding: const EdgeInsets.all(16),
        searchInputDecoration: const InputDecoration(
          hintText: 'Start typing to search',
          prefixIcon: Icon(Icons.search_rounded),
        ),
        isSearchable: true,
        onValuePicked: (Country country) =>
            Navigator.of(dialogContext).pop(country),
      ),
    );

    if (!context.mounted || picked == null) return;
    controller.text = picked.name;
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: const ValueKey('current_country'),
      controller: controller,
      enabled: enabled,
      textCapitalization: TextCapitalization.words,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: 'Current country',
        hintText: 'Search or choose a country',
        prefixIcon: const Icon(Icons.public_rounded),
        suffixIcon: IconButton(
          tooltip: 'Choose country',
          onPressed: enabled ? () => _pick(context) : null,
          icon: const Icon(Icons.arrow_drop_down_rounded),
        ),
      ),
      onChanged: (_) => onChanged(),
      validator: (_) => validator(),
    );
  }
}
