import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/role_permissions.dart';
import '../../shared/widgets/app_page.dart';
import '../../health_assessment/widgets/client_details_form.dart';
import '../../../model/authorization/account.dart';
import '../../../repo/authorization/authorization_repository.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, this.clientId});

  final String? clientId;

  @override
  Widget build(BuildContext context) => switch (clientId) {
    final uid? => ClientDetailsForm(key: ValueKey(uid), clientId: uid),
    null => const _StaffProfile(),
  };
}

class _StaffProfile extends ConsumerStatefulWidget {
  const _StaffProfile();

  @override
  ConsumerState<_StaffProfile> createState() => _StaffProfileState();
}

class _StaffProfileState extends ConsumerState<_StaffProfile> {
  final _name = TextEditingController();
  FitNepAccount? _account;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _update({bool save = false}) async {
    if (save && _name.text.trim().isEmpty) {
      setState(() => _error = 'Enter your full name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await ref
          .read(authorizationRepositoryProvider)
          .request(
            'profile/me',
            method: save ? 'PATCH' : 'GET',
            data: save ? {'full_name': _name.text.trim()} : null,
          );
      if (!mounted) return;
      final current = FitNepAccount.fromJson(
        Map<String, dynamic>.from(data['account'] as Map),
      );
      setState(() {
        _account = current;
        _name.text = current.fullName;
      });
      if (save) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Profile updated.')));
      }
    } catch (failure) {
      if (mounted) setState(() => _error = failure.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'My profile',
    alignment: Alignment.topCenter,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy && _account == null)
          const Center(child: CircularProgressIndicator()),
        if (_error case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_account case final current?) ...[
          Text('Sign-in email', style: Theme.of(context).textTheme.labelLarge),
          Text(current.email),
          const SizedBox(height: 8),
          Text(current.role.label),
          const SizedBox(height: 24),
          TextField(
            controller: _name,
            enabled: !_busy,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'Full name',
              hintText: 'e.g. Asha Sharma',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : () => _update(save: true),
            child: const Text('Save profile'),
          ),
        ] else if (!_busy)
          TextButton(onPressed: _update, child: const Text('Try again')),
      ],
    ),
  );
}
