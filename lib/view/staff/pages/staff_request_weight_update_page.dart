import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/authorization/assigned_client.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../viewmodel/staff/weight_request_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/staff_client_directory.dart';

/// Screen where authorized staff requests that a client record a weight update.
///
/// Staff selects an assigned client, optionally adds a message, and submits
/// the request. The request is stored via the backend API and the client is
/// notified through the existing notification system.
class StaffRequestWeightUpdatePage extends ConsumerStatefulWidget {
  const StaffRequestWeightUpdatePage({super.key});

  @override
  ConsumerState<StaffRequestWeightUpdatePage> createState() =>
      _StaffRequestWeightUpdatePageState();
}

class _StaffRequestWeightUpdatePageState
    extends ConsumerState<StaffRequestWeightUpdatePage> {
  AssignedClient? _selectedClient;
  final _messageController = TextEditingController();
  bool _submitting = false;
  String? _error;
  final List<AssignedClient> _clients = [];
  bool _loadingClients = true;

  @override
  void initState() {
    super.initState();
    _loadClients();
  }

  @override
  void dispose() {
    _messageController.dispose();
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
        _loadingClients = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingClients = false);
    }
  }

  Future<void> _submit() async {
    if (_selectedClient == null) {
      setState(() => _error = 'Please select a client.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final session = ref.read(routeSessionProvider).value;
      if (session == null) {
        setState(() {
          _submitting = false;
          _error = 'Session unavailable. Please sign in again.';
        });
        return;
      }
      final controller = ref.read(weightRequestControllerProvider);
      await controller.requestUpdate(
        WeightRequestParams(
          clientId: _selectedClient!.id,
          repository: ref.read(authorizationRepositoryProvider),
          staffId: session.uid,
          message: _messageController.text.trim().isEmpty
              ? null
              : _messageController.text.trim(),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        'Weight update request sent to ${_selectedClient!.fullName}.',
        tone: FitTone.success,
      );
      context.pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error is AuthorizationFailure
            ? error.message
            : 'Could not send the request. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: const FitAppBar(title: 'Request weight update'),
      body: _loadingClients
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
                  'Select a client to request a weight update from.',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'The client will receive a notification and can record '
                  'their weight in response.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                FitCardColumn(
                  children: [
                    for (final client in _clients)
                      StaffClientRow(
                        key: ValueKey(
                          'staff_weight_request_client_${client.id}',
                        ),
                        client: client,
                        onTap: () => setState(() => _selectedClient = client),
                        trailing: _selectedClient?.id == client.id
                            ? Icon(
                                Icons.check_circle_rounded,
                                color: fitToneColors(
                                  context,
                                  FitTone.success,
                                ).foreground,
                                semanticLabel: 'Selected',
                              )
                            : const Icon(Icons.chevron_right_rounded),
                      ),
                  ],
                ),
                if (_selectedClient case final client?) ...[
                  const SizedBox(height: AppSpacing.lg),
                  FitCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpacing.md,
                      children: [
                        TextField(
                          controller: _messageController,
                          maxLines: 3,
                          decoration: InputDecoration(
                            labelText:
                                'Message to ${client.fullName} (optional)',
                            hintText:
                                'For example: Please record your weight this '
                                'morning.',
                          ),
                        ),
                        if (_error case final error?) FitErrorText(error),
                        FilledButton(
                          onPressed: _submitting ? null : _submit,
                          child: _submitting
                              ? const FitSpinner()
                              : const Text('Send request'),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
