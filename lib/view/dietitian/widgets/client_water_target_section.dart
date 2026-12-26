import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/water_intake.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/client/water_intake_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

/// The water target of one assigned client.
final clientWaterTargetProvider = FutureProvider.autoDispose
    .family<WaterTargetSettings, String>(
      (ref, clientId) =>
          ref.watch(waterIntakeRepositoryProvider).target(clientId),
      retry: (_, _) => null,
    );

/// Shows and sets the client's daily water target. A change always starts the
/// next Nepal day; the server decides that date.
class ClientWaterTargetSection extends ConsumerWidget {
  const ClientWaterTargetSection({required this.clientId, super.key});

  final String clientId;

  static const editKey = Key('dietitian_water_target_edit');
  static const fieldKey = Key('dietitian_water_target_field');
  static const saveKey = Key('dietitian_water_target_save');

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    WaterTargetSettings settings,
  ) async {
    final saved = await showFitSheet<WaterTargetSettings>(
      context,
      builder: (_) => _WaterTargetSheet(clientId: clientId, settings: settings),
    );
    if (!context.mounted) return;
    // Also after a cancelled or refused change, which may be out of date.
    ref.invalidate(clientWaterTargetProvider(clientId));
    if (saved == null) return;
    ScaffoldMessenger.of(context).showMessage(
      saved.nextMl == null
          ? 'Water target unchanged.'
          : 'Water target saved. It starts tomorrow.',
      tone: FitTone.success,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = clientWaterTargetProvider(clientId);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Water target'),
        const SizedBox(height: AppSpacing.md),
        FitCard(
          child: ref
              .watch(provider)
              .when(
                loading: () => const FitLoadingState(),
                error: (error, _) => FitInlineError(
                  message: friendlyErrorMessage(
                    error,
                    action: 'load the water target',
                  ),
                  onRetry:
                      error is AuthorizationRequestFailure &&
                          error.isAccessDenied
                      ? null
                      : () => ref.invalidate(provider),
                ),
                data: (settings) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.xs,
                  children: [
                    Text(
                      '${formatWater(settings.currentMl)} a day',
                      style: theme.textTheme.titleLarge,
                    ),
                    Text(
                      settings.isDefault
                          ? 'Default target. The client cannot earn the '
                                'Hydration Hero badge until you set a target.'
                          : 'Set by the dietitian.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (settings.nextMl case final next?)
                      Text('From tomorrow: ${formatWater(next)}'),
                    const SizedBox(height: AppSpacing.xs),
                    OutlinedButton.icon(
                      key: editKey,
                      onPressed: () => unawaited(_edit(context, ref, settings)),
                      icon: const Icon(Icons.water_drop_outlined),
                      label: Text(
                        settings.isDefault && settings.nextMl == null
                            ? 'Set target'
                            : 'Change target',
                      ),
                    ),
                  ],
                ),
              ),
        ),
      ],
    );
  }
}

class _WaterTargetSheet extends ConsumerStatefulWidget {
  const _WaterTargetSheet({required this.clientId, required this.settings});

  final String clientId;
  final WaterTargetSettings settings;

  @override
  ConsumerState<_WaterTargetSheet> createState() => _WaterTargetSheetState();
}

class _WaterTargetSheetState extends ConsumerState<_WaterTargetSheet> {
  final _form = GlobalKey<FormState>();
  late final _target = TextEditingController(
    text: '${widget.settings.nextMl ?? widget.settings.currentMl}',
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(waterIntakeRepositoryProvider)
          .saveTarget(
            widget.clientId,
            targetMl: int.parse(_target.text),
            revision: widget.settings.revision,
          );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            error is AuthorizationRequestFailure &&
                error.apiCode == 'target-changed'
            ? 'This target was changed in the meantime. Close this and open '
                  'it again to see the new one.'
            : friendlyErrorMessage(error, action: 'save the water target');
      });
    }
  }

  @override
  Widget build(BuildContext context) => FitSheetBody(
    title: 'Daily water target',
    children: [
      const Text(
        'It starts tomorrow (Nepal time), so today’s goal does not change.',
      ),
      const SizedBox(height: AppSpacing.lg),
      Form(
        key: _form,
        child: TextFormField(
          key: ClientWaterTargetSection.fieldKey,
          controller: _target,
          enabled: !_saving,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(4),
          ],
          decoration: const InputDecoration(
            labelText: 'Target',
            suffixText: 'ml',
          ),
          validator: (value) {
            final target = int.tryParse(value ?? '');
            return target == null ||
                    target < minWaterTargetMl ||
                    target > maxWaterTargetMl
                ? 'Enter a target between 500 and 6,000 ml.'
                : null;
          },
        ),
      ),
      if (_error case final error?) ...[
        const SizedBox(height: AppSpacing.md),
        FitErrorText(error),
      ],
      const SizedBox(height: AppSpacing.lg),
      FilledButton(
        key: ClientWaterTargetSection.saveKey,
        onPressed: _saving ? null : () => unawaited(_save()),
        child: _saving ? const FitSpinner() : const Text('Save target'),
      ),
    ],
  );
}
