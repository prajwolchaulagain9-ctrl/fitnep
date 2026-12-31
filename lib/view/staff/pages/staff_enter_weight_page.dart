import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/authorization/assigned_client.dart';
import '../../../model/client/weight_entry_permission.dart';
import '../../../model/client/weight_record.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../viewmodel/client/weight_record.dart';
import '../../../viewmodel/staff/weight_entry_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/staff_client_directory.dart';

/// Screen where authorized staff enters a client's weight with explicit
/// consent.
///
/// Staff selects an assigned client, checks for existing consent permission,
/// and if none exists, presents a consent confirmation dialog. Once consent is
/// confirmed, staff enters the weight and measurement date. The weight is
/// saved with source = staff and the permission reference is recorded.
class StaffEnterWeightPage extends ConsumerStatefulWidget {
  const StaffEnterWeightPage({super.key});

  @override
  ConsumerState<StaffEnterWeightPage> createState() =>
      _StaffEnterWeightPageState();
}

class _StaffEnterWeightPageState extends ConsumerState<StaffEnterWeightPage> {
  AssignedClient? _selectedClient;
  WeightEntryPermission? _activePermission;
  final _weightController = TextEditingController();
  String _selectedDate = weightRecordDateId(DateTime.now());
  bool _loading = true;
  bool _submitting = false;
  bool _checkingPermission = false;
  String? _error;
  final List<AssignedClient> _clients = [];

  @override
  void initState() {
    super.initState();
    _loadClients();
  }

  @override
  void dispose() {
    _weightController.dispose();
    super.dispose();
  }

  Future<void> _loadClients() async {
    try {
      final page = await ref
          .read(authorizationRepositoryProvider)
          .assignedClients(search: null);
      if (!mounted) return;
      setState(() {
        _clients
          ..clear()
          ..addAll(page.clients);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _checkPermission() async {
    if (_selectedClient == null) return;
    setState(() => _checkingPermission = true);
    try {
      final controller = ref.read(weightEntryControllerProvider);
      final hasPermission = await controller.hasActivePermission(
        WeightEntryParams(
          clientId: _selectedClient!.id,
          repository: ref.read(authorizationRepositoryProvider),
          staffId: _staffId,
        ),
      );
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _activePermission = hasPermission
            ? WeightEntryPermission(
                id: '',
                clientId: _selectedClient!.id,
                staffId: _staffId,
                grantedAt: DateTime.now().toUtc(),
                isActive: true,
              )
            : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _checkingPermission = false);
    }
  }

  String get _staffId {
    final session = ref.read(routeSessionProvider).value;
    return session?.uid ?? '';
  }

  Future<void> _requestConsent() async {
    if (_selectedClient == null) return;
    setState(() => _checkingPermission = true);
    try {
      final controller = ref.read(weightEntryControllerProvider);
      final permission = await controller.grantPermission(
        WeightEntryParams(
          clientId: _selectedClient!.id,
          repository: ref.read(authorizationRepositoryProvider),
          staffId: _staffId,
        ),
      );
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _activePermission = permission;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _error = error is AuthorizationFailure
            ? error.message
            : 'Could not request consent. Please try again.';
      });
    }
  }

  Future<void> _submit() async {
    if (_selectedClient == null) {
      setState(() => _error = 'Please select a client.');
      return;
    }
    if (_activePermission == null || !_activePermission!.isValid) {
      setState(
        () => _error = 'Client consent is required before entering a weight.',
      );
      return;
    }
    final weightValidation = validateWeight(_weightController.text);
    if (!weightValidation.isValid) {
      setState(() => _error = weightValidation.message);
      return;
    }
    final dateValidation = validateMeasurementDate(_selectedDate);
    if (!dateValidation.isValid) {
      setState(() => _error = dateValidation.message);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final controller = ref.read(weightEntryControllerProvider);
      await controller.enterWeight(
        params: WeightEntryParams(
          clientId: _selectedClient!.id,
          repository: ref.read(authorizationRepositoryProvider),
          staffId: _staffId,
        ),
        weightKg: double.parse(_weightController.text.trim()),
        measurementDate: _selectedDate,
        permissionReference: _activePermission!.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showMessage('Weight entered successfully.', tone: FitTone.success);
      context.pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error is AuthorizationFailure
            ? error.message
            : 'Could not enter the weight. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _pickDate() async {
    final now = nepalWallClock(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      currentDate: now,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = weightCalendarDateId(picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: const FitAppBar(title: 'Enter client weight'),
      body: _loading
          ? const FitLoadingState(label: 'Loading your clients')
          : _clients.isEmpty
          ? const FitEmptyState(
              icon: Icons.people_outline_rounded,
              title: 'No assigned clients',
              message: 'Clients assigned to you will appear here.',
            )
          : FitPageScroll(
              children: [
                Text(
                  'Enter a weight measurement on behalf of a client.',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Explicit client consent is required before a staff member '
                  'can enter a weight. Consent is recorded with a timestamp '
                  'and permission reference.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                FitCardColumn(
                  children: [
                    for (final client in _clients)
                      StaffClientRow(
                        key: ValueKey('staff_weight_entry_client_${client.id}'),
                        client: client,
                        onTap: () {
                          setState(() => _selectedClient = client);
                          _checkPermission();
                        },
                        trailing: _selectedClient?.id == client.id
                            ? _ConsentIcon(granted: _activePermission != null)
                            : const Icon(Icons.chevron_right_rounded),
                      ),
                  ],
                ),
                if (_selectedClient case final client?) ...[
                  const SizedBox(height: AppSpacing.lg),
                  if (_checkingPermission)
                    const FitLoadingState(label: 'Checking consent')
                  else if (_activePermission case final permission?)
                    _entryCard(client, permission)
                  else
                    _consentCard(client),
                ],
              ],
            ),
    );
  }

  Widget _consentCard(AssignedClient client) => FitCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        Text(
          'Consent required for ${client.fullName}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          'You need explicit consent from this client before entering their '
          'weight. Request consent to proceed.',
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        FilledButton(
          onPressed: _requestConsent,
          child: const Text('Request consent'),
        ),
      ],
    ),
  );

  Widget _entryCard(
    AssignedClient client,
    WeightEntryPermission permission,
  ) => FitCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Consent granted for ${client.fullName}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const StatusChip(label: 'Consent active', tone: FitTone.success),
          ],
        ),
        Text(
          'Consent recorded on ${_formatDate(permission.grantedAt)}.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        TextField(
          controller: _weightController,
          decoration: const InputDecoration(
            labelText: 'Weight (kg)',
            hintText: '70',
            suffixText: 'kg',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.calendar_today_outlined),
          title: const Text('Measurement date'),
          subtitle: Text(_selectedDate),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _pickDate,
        ),
        if (_error case final error?) FitErrorText(error),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting ? const FitSpinner() : const Text('Enter weight'),
        ),
      ],
    ),
  );

  String _formatDate(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }
}

class _ConsentIcon extends StatelessWidget {
  const _ConsentIcon({required this.granted});

  final bool granted;

  @override
  Widget build(BuildContext context) => Icon(
    granted ? Icons.check_circle_rounded : Icons.error_outline_rounded,
    color: fitToneColors(
      context,
      granted ? FitTone.success : FitTone.warning,
    ).foreground,
    semanticLabel: granted ? 'Consent active' : 'Consent required',
  );
}
