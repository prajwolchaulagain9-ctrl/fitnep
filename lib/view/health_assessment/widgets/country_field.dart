import 'package:flutter/material.dart';

import '../../../constants/countries.dart';

/// Country input with a searchable picker. Typing still works, so a country
/// missing from the list (or a legacy saved value) is never blocking.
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
    final value = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: _CountryPicker(selected: controller.text.trim()),
      ),
    );
    if (!context.mounted || value == null || value.isEmpty) return;
    controller.text = value;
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

class _CountryPicker extends StatefulWidget {
  const _CountryPicker({required this.selected});

  final String selected;

  @override
  State<_CountryPicker> createState() => _CountryPickerState();
}

class _CountryPickerState extends State<_CountryPicker> {
  final _search = TextEditingController();
  late List<String> _matches = _filter('');

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> _filter(String query) {
    final trimmed = query.trim().toLowerCase();
    final preferred = <String>[
      if (widget.selected.isNotEmpty) widget.selected,
      'Nepal',
    ];
    final ordered = <String>[
      ...preferred.where(countries.contains).toSet(),
      ...countries.where((country) => !preferred.contains(country)),
    ];
    if (trimmed.isEmpty) return ordered;
    return ordered
        .where((country) => country.toLowerCase().contains(trimmed))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.78,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Select your country',
              style: theme.textTheme.titleLarge,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: TextField(
              controller: _search,
              autofocus: false,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search countries',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _search.clear();
                          setState(() => _matches = _filter(''));
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
              onChanged: (value) => setState(() => _matches = _filter(value)),
            ),
          ),
          Expanded(
            child: _matches.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No country matches “${_search.text.trim()}”. '
                        'You can type it directly in the field.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: _matches.length,
                    itemBuilder: (context, index) {
                      final country = _matches[index];
                      final selected = country == widget.selected;
                      return ListTile(
                        title: Text(country),
                        selected: selected,
                        trailing: selected
                            ? const Icon(Icons.check_rounded)
                            : null,
                        onTap: () => Navigator.of(context).pop(country),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
