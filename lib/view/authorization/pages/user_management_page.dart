import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../routes/route_access_gate.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../model/authorization/account.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../shared/status_badges.dart';
import '../../shared/top_back_button.dart';

class UserManagementPage extends ConsumerStatefulWidget {
  const UserManagementPage({super.key});
  @override
  ConsumerState<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends ConsumerState<UserManagementPage> {
  late Future<List<FitNepAccount>> users;
  bool saving = false;
  int inputRevision = 0;
  String? error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    users = ref
        .read(authorizationRepositoryProvider)
        .all('admin/users', 'users')
        .then((rows) => rows.map(FitNepAccount.fromJson).toList());
  }

  Future<void> _change(FitNepAccount user, Map<String, dynamic> change) async {
    final description = switch (change) {
      {'role': final String role} =>
        'Change ${user.fullName} from ${user.role.label} to ${parseRole(role)!.label}?',
      {'payments_verify': final bool enabled} =>
        '${enabled ? 'Give' : 'Remove'} payment verification access for ${user.fullName}?',
      {'plans_review': final bool enabled} =>
        '${enabled ? 'Give' : 'Remove'} plan review queue access for ${user.fullName}?',
      _ =>
        '${change['account_status'] == 'active' ? 'Activate' : 'Deactivate'} ${user.fullName}\'s account?',
    };
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Update account'),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (approved != true) {
      setState(() => inputRevision++);
      return;
    }
    setState(() {
      saving = true;
      inputRevision++;
      error = null;
    });
    try {
      await ref
          .read(authorizationRepositoryProvider)
          .request(
            'admin/users/${Uri.encodeComponent(user.id)}',
            method: 'PATCH',
            data: change,
          );
      if (mounted) {
        setState(_load);
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Account updated.')));
      }
    } catch (failure) {
      if (mounted) {
        setState(
          () => error = friendlyErrorMessage(
            failure,
            action: 'update the account',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _assign(FitNepAccount client) async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final repo = ref.read(authorizationRepositoryProvider);
      final results = await Future.wait([
        repo.all('admin/users', 'users', query: {'role': 'dietitian'}),
        repo.all('admin/users', 'users', query: {'role': 'staff'}),
        repo.all('admin/users', 'users', query: {'role': 'admin'}),
        repo.request(
          'admin/clients/${Uri.encodeComponent(client.id)}/assignment',
        ),
      ]);
      final dietitians = (results[0] as List<Map<String, dynamic>>)
          .map(FitNepAccount.fromJson)
          .where((u) => u.isActive)
          .toList();
      final staff = [
        ...(results[1] as List<Map<String, dynamic>>),
        ...(results[2] as List<Map<String, dynamic>>),
      ].map(FitNepAccount.fromJson).where((u) => u.isActive).toList();
      final current =
          (results[3] as Map<String, dynamic>)['assignment'] as Map?;
      String? dietitian = current?['dietitian_id'] as String?;
      if (!dietitians.any((user) => user.id == dietitian)) dietitian = null;
      final selected = (current?['staff_ids'] as List? ?? [])
          .cast<String>()
          .where((id) => staff.any((user) => user.id == id))
          .toSet();
      if (!mounted) return;
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text('Care team for ${client.fullName}'),
            content: SizedBox(
              width: 380,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: dietitian ?? '',
                      decoration: const InputDecoration(
                        labelText: 'Assigned dietitian',
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Unassigned'),
                        ),
                        for (final user in dietitians)
                          DropdownMenuItem(
                            value: user.id,
                            child: Text(
                              user.fullName.isEmpty
                                  ? user.email
                                  : user.fullName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) =>
                          update(() => dietitian = value == '' ? null : value),
                    ),
                    if (dietitians.isEmpty)
                      const Text('No active dietitians are available.'),
                    if (!client.isActive) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'The assignment takes effect when the account is reactivated.',
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Text(
                      'Choose additional care team members. Assigned staff review plans and publish them to the client when the client shares nutrition records.',
                    ),
                    for (final user in staff)
                      CheckboxListTile(
                        title: Text(user.fullName),
                        subtitle: Text(user.role.label),
                        value: selected.contains(user.id),
                        onChanged: (value) => update(() {
                          if (value == true) {
                            selected.add(user.id);
                          } else {
                            selected.remove(user.id);
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save assignment'),
              ),
            ],
          ),
        ),
      );
      if (save == true && mounted) {
        await repo.request(
          'admin/clients/${Uri.encodeComponent(client.id)}/assignment',
          method: 'PUT',
          data: {'dietitian_id': dietitian, 'staff_ids': selected.toList()},
        );
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Care team updated.')));
        }
      }
    } catch (failure) {
      if (mounted) {
        setState(
          () => error = friendlyErrorMessage(
            failure,
            action: 'update the care team',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ownId = ref.watch(routeSessionProvider).value?.uid;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Users and roles'),
        actions: [
          IconButton(
            onPressed: saving ? null : () => setState(_load),
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
        ],
      ),
      body: Column(
        children: [
          if (saving) const LinearProgressIndicator(),
          if (error != null)
            Padding(padding: const EdgeInsets.all(16), child: Text(error!)),
          Expanded(
            child: FutureBuilder(
              future: users,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return FitErrorState(
                    title: 'Accounts unavailable',
                    message: friendlyErrorMessage(
                      snapshot.error,
                      action: 'load accounts',
                    ),
                    onRetry: saving ? null : () => setState(_load),
                  );
                }
                if (!snapshot.hasData) {
                  return const FitLoadingState();
                }
                if (snapshot.data!.isEmpty) {
                  return const Center(child: Text('No accounts found.'));
                }
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        for (final user in snapshot.data!)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: FitCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _AccountHeader(user: user),
                                  const SizedBox(height: 12),
                                  DropdownButtonFormField<FitNepRole>(
                                    key: ValueKey((
                                      user.id,
                                      user.role,
                                      inputRevision,
                                    )),
                                    initialValue: user.role,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Assigned role',
                                    ),
                                    items: [
                                      for (final role in FitNepRole.values)
                                        DropdownMenuItem(
                                          value: role,
                                          child: Text(role.label),
                                        ),
                                    ],
                                    onChanged: saving || ownId == user.id
                                        ? null
                                        : (role) {
                                            if (role != null &&
                                                role != user.role) {
                                              _change(user, {
                                                'role': role.name,
                                              });
                                            }
                                          },
                                  ),
                                  SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('Account active'),
                                    value: user.isActive,
                                    onChanged: saving || ownId == user.id
                                        ? null
                                        : (active) => _change(user, {
                                            'account_status': active
                                                ? 'active'
                                                : 'inactive',
                                          }),
                                  ),
                                  if (user.role == FitNepRole.staff)
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: const Text('Can verify payments'),
                                      value: user.paymentsVerify,
                                      onChanged: saving || !user.isActive
                                          ? null
                                          : (enabled) => _change(user, {
                                              'payments_verify': enabled,
                                            }),
                                    ),
                                  if (user.role == FitNepRole.staff)
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: const Text(
                                        'Plan review queue access',
                                      ),
                                      value: user.plansReview,
                                      onChanged: saving || !user.isActive
                                          ? null
                                          : (enabled) => _change(user, {
                                              'plans_review': enabled,
                                            }),
                                    ),
                                  if (user.role == FitNepRole.client)
                                    OutlinedButton.icon(
                                      onPressed: saving
                                          ? null
                                          : () => _assign(user),
                                      icon: const Icon(
                                        Icons.group_add_outlined,
                                      ),
                                      label: const Text('Assign care team'),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Initials, name, email and toned role and status chips for one account.
class _AccountHeader extends StatelessWidget {
  const _AccountHeader({required this.user});

  final FitNepAccount user;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = user.fullName.isEmpty ? user.email : user.fullName;
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => word[0].toUpperCase())
        .join();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: CircleAvatar(
            radius: 22,
            backgroundColor: colors.primaryContainer,
            child: Text(
              initials.isEmpty ? '?' : initials,
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onPrimaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: theme.textTheme.titleMedium),
              Text(
                user.email,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  StatusChip(label: user.role.label, tone: roleTone),
                  if (!user.isActive)
                    const StatusChip(label: 'Inactive', tone: FitTone.danger),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
