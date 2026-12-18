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
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';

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
      setState(() => _error =
          'Client consent is required before entering a weight.');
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
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Weight entered successfully.')),
        );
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
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: nepalWallClock(now),
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = weightRecordDateId(picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Enter client weight',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_clients.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No assigned clients available.',
                ),
              ),
            )
          else
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Enter a weight measurement on behalf of a client.',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Explicit client consent is required before a staff member '
                    'can enter a weight. Consent is recorded with a timestamp '
                    'and permission reference.',
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _clients.length,
                      itemBuilder: (context, index) {
                        final client = _clients[index];
                        final isSelected = _selectedClient?.id == client.id;
                        return FitCard(
                          key: ValueKey(
                            'staff_weight_entry_client_${client.id}',
                          ),
                          onTap: () {
                            setState(() => _selectedClient = client);
                            _checkPermission();
                          },
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer,
                              child: Text(
                                _initials(client.fullName.isEmpty
                                    ? client.email
                                    : client.fullName),
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onPrimaryContainer,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ),
                            title: Text(
                              client.fullName.isEmpty
                                  ? client.email
                                  : client.fullName,
                            ),
                            subtitle: Text(client.email),
                            trailing: isSelected
                                ? (_activePermission == null
                                    ? Icon(
                                        Icons.error_outline,
                                        color: fitToneColors(
                                          context,
                                          FitTone.warning,
                                        ).foreground,
                                      )
                                    : Icon(
                                        Icons.check_circle,
                                        color: fitToneColors(
                                          context,
                                          FitTone.success,
                                        ).foreground,
                                      ))
                                : const Icon(Icons.chevron_right_rounded),
                          ),
                        );
                      },
                    ),
                  ),
                  if (_selectedClient != null) ...[
                    const SizedBox(height: 16),
                    if (_checkingPermission)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_activePermission == null) ...[
                      FitCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 12,
                          children: [
                            Text(
                              'Consent required for ${_selectedClient!.fullName}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'You need explicit consent from this client '
                              'before entering their weight. Request consent '
                              'to proceed.',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed:
                                  _checkingPermission ? null : _requestConsent,
                              child: _checkingPermission
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Request consent'),
                            ),
                          ],
                        ),
                      ),
                    ]
                    else ...[
                      FitCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 12,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Consent granted for '
                                    '${_selectedClient!.fullName}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ),
                                const StatusChip(
                                  label: 'Consent active',
                                  tone: FitTone.success,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Consent recorded on '
                              '${_formatDate(_activePermission!.grantedAt)}.',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Weight (kg)',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            TextField(
                              controller: _weightController,
                              decoration: const InputDecoration(
                                hintText: '70',
                                suffixText: 'kg',
                                border: OutlineInputBorder(),
                              ),
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                            ),
                            const SizedBox(height: 16),
                            ListTile(
                              leading: const Icon(Icons.calendar_today_outlined),
                              title: const Text('Measurement date'),
                              subtitle: Text(_selectedDate),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: _pickDate,
                            ),
                            if (_error != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                _error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                            const SizedBox(height: 24),
                            FilledButton(
                              onPressed: _submitting ? null : _submit,
                              child: _submitting
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Enter weight'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  static String _initials(String name) {
    final words =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final letters = words.take(2).map((word) => word[0].toUpperCase()).join();
    return letters.isEmpty ? '?' : letters;
  }
}
