import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/authorization/assigned_client.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../viewmodel/staff/weight_request_controller.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';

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
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Weight update request sent to ${_selectedClient!.fullName}.',
            ),
          ),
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
    return AppPage(
      title: 'Request weight update',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loadingClients)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_clients.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No assigned clients available to request a weight update from.',
                ),
              ),
            )
          else
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Select a client to request a weight update from.',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'The client will receive a notification and can record '
                    'their weight in response.',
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
                            'staff_weight_request_client_${client.id}',
                          ),
                          onTap: () => setState(() => _selectedClient = client),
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
                                ? Icon(
                                    Icons.check_circle,
                                    color: fitToneColors(
                                      context,
                                      FitTone.success,
                                    ).foreground,
                                  )
                                : const Icon(Icons.chevron_right_rounded),
                          ),
                        );
                      },
                    ),
                  ),
                  if (_selectedClient != null) ...[
                    const SizedBox(height: 16),
                    FitCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: [
                          Text(
                            'Message to ${_selectedClient!.fullName} (optional)',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          TextField(
                            controller: _messageController,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              hintText:
                                  'For example: Please record your weight this morning.',
                              border: OutlineInputBorder(),
                            ),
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
                                : const Text('Send request'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  static String _initials(String name) {
    final words =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final letters = words.take(2).map((word) => word[0].toUpperCase()).join();
    return letters.isEmpty ? '?' : letters;
  }
}
