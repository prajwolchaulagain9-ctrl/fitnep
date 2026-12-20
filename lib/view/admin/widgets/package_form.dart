import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../model/admin/package_entity.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// What the package form sends once every field is valid. A goal-based
/// package has no duration.
typedef PackageFormValues = ({
  String name,
  int? durationMonths,
  double price,
  String featureDescription,
});

/// The fields, checks and save button for a new or an existing package.
///
/// [onSave] sends the values and closes the page; when it throws, the form
/// keeps what was typed and shows why. Leaving an existing package with
/// unsaved edits asks first.
class PackageForm extends StatefulWidget {
  const PackageForm({
    required this.keyPrefix,
    required this.submitKey,
    required this.submitLabel,
    required this.savingLabel,
    required this.errorAction,
    required this.onSave,
    this.package,
    super.key,
  });

  /// The fields are keyed `<keyPrefix>_name_field` and so on.
  final String keyPrefix;
  final Key submitKey;
  final String submitLabel;
  final String savingLabel;

  /// Completes "Could not …" when saving fails.
  final String errorAction;
  final Future<void> Function(PackageFormValues values) onSave;

  /// The package being edited, or null for a new one.
  final PackageEntity? package;

  @override
  State<PackageForm> createState() => _PackageFormState();
}

class _PackageFormState extends State<PackageForm> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.package?.name);
  late final _duration = TextEditingController(
    text: widget.package?.durationMonths?.toString(),
  );
  late final _price = TextEditingController(
    text: switch (widget.package?.price) {
      null => null,
      final price when price % 1 == 0 => price.toInt().toString(),
      final price => price.toString(),
    },
  );
  late final _features = TextEditingController(
    text: widget.package?.featureDescription,
  );
  late bool _goalBased =
      widget.package != null && widget.package!.durationMonths == null;
  bool _submitting = false;
  bool _edited = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final field in [_name, _duration, _price, _features]) {
      field.addListener(_markEdited);
    }
  }

  @override
  void dispose() {
    for (final field in [_name, _duration, _price, _features]) {
      field.dispose();
    }
    super.dispose();
  }

  void _markEdited() {
    if (!_edited) setState(() => _edited = true);
  }

  Future<void> _submit() async {
    if (_submitting || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onSave((
        name: _name.text.trim(),
        durationMonths: _goalBased ? null : int.parse(_duration.text.trim()),
        price: double.parse(_price.text.trim()),
        featureDescription: _features.text.trim(),
      ));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = friendlyErrorMessage(error, action: widget.errorAction);
      });
    }
  }

  Future<void> _confirmDiscard() async {
    final navigator = Navigator.of(context);
    final leave = await confirmAction(
      context,
      title: 'Discard changes?',
      message: 'Your unsaved edits will be lost if you go back.',
      cancelLabel: 'Keep editing',
      confirmLabel: 'Discard',
      destructive: true,
    );
    if (leave && mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: widget.package == null || !_edited || _submitting,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _confirmDiscard();
    },
    child: Form(
      key: _formKey,
      child: FitPageScroll(
        children: [
          TextFormField(
            key: Key('${widget.keyPrefix}_name_field'),
            controller: _name,
            enabled: !_submitting,
            textInputAction: TextInputAction.next,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: 'Package name',
              hintText: 'e.g. Premium Fitness',
              prefixIcon: Icon(Icons.inventory_2_outlined),
            ),
            validator: _validateName,
          ),
          const SizedBox(height: AppSpacing.sm),
          SwitchListTile(
            title: const Text('Goal-based program'),
            subtitle: const Text(
              'Ends when an admin confirms the goal is reached',
            ),
            contentPadding: EdgeInsets.zero,
            value: _goalBased,
            onChanged: _submitting
                ? null
                : (value) => setState(() {
                    _goalBased = value;
                    _edited = true;
                  }),
          ),
          if (!_goalBased) ...[
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              key: Key('${widget.keyPrefix}_duration_field'),
              controller: _duration,
              enabled: !_submitting,
              textInputAction: TextInputAction.next,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Duration (months)',
                hintText: 'e.g. 3',
                prefixIcon: Icon(Icons.calendar_month_outlined),
              ),
              validator: _validateDuration,
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          TextFormField(
            key: Key('${widget.keyPrefix}_price_field'),
            controller: _price,
            enabled: !_submitting,
            textInputAction: TextInputAction.next,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
            ],
            decoration: const InputDecoration(
              labelText: 'Price (NPR)',
              hintText: 'e.g. 2500',
              prefixIcon: Icon(Icons.payments_outlined),
            ),
            validator: _validatePrice,
          ),
          const SizedBox(height: AppSpacing.lg),
          TextFormField(
            key: Key('${widget.keyPrefix}_feature_field'),
            controller: _features,
            enabled: !_submitting,
            minLines: 4,
            maxLines: 7,
            maxLength: 1000,
            textInputAction: TextInputAction.newline,
            decoration: const InputDecoration(
              labelText: 'Feature description',
              hintText: 'Describe what customers receive in this package.',
              alignLabelWithHint: true,
            ),
            validator: _validateFeatures,
          ),
          if (_error case final error?) ...[
            const SizedBox(height: AppSpacing.sm),
            FitNotice(tone: FitTone.danger, message: error, liveRegion: true),
          ],
          const SizedBox(height: AppSpacing.xl),
          FilledButton.icon(
            key: widget.submitKey,
            onPressed: _submitting ? null : _submit,
            icon: _submitting
                ? const FitSpinner()
                : const Icon(Icons.save_outlined),
            label: Text(_submitting ? widget.savingLabel : widget.submitLabel),
          ),
        ],
      ),
    ),
  );
}

String? _validateName(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Package name is required.';
  if (text.length > 100) return 'Use 100 characters or fewer.';
  return null;
}

String? _validateDuration(String? value) {
  final duration = int.tryParse(value?.trim() ?? '');
  if (duration == null || duration <= 0) {
    return 'Enter a positive whole number of months.';
  }
  if (duration > 120) return 'Duration cannot exceed 120 months.';
  return null;
}

String? _validatePrice(String? value) {
  final price = double.tryParse(value?.trim() ?? '');
  if (price == null || !price.isFinite || price <= 0) {
    return 'Enter a valid positive price.';
  }
  if (price > 100000000) return 'Price is too large.';
  return null;
}

String? _validateFeatures(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Feature description is required.';
  if (text.length > 1000) return 'Use 1000 characters or fewer.';
  return null;
}
