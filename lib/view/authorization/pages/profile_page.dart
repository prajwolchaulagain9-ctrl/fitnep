import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../model/authorization/account.dart';
import '../../../model/authorization/profile_age.dart';
import '../widgets/birth_date_field.dart';
import '../widgets/profile_guardian_consent.dart';
import '../../../model/authorization/role_permissions.dart';
import '../../../repo/notifications/reminder_preferences_repository.dart';
import '../../../repo/shared/firebase_providers.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/packages/membership_controller.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../account/widgets/account_header.dart';
import '../../authentication/confirm_sign_out.dart';
import '../../authentication/widgets/dashboard_sign_out_button.dart';
import '../../notifications/widgets/notification_settings.dart';
import '../../shared/top_back_button.dart';

/// How the signed-in person signs in ("Google", "Email and password"), or
/// null when it cannot be read (for example before Firebase is ready).
final signInMethodProvider = Provider.autoDispose<String?>((ref) {
  try {
    final user = ref.watch(firebaseAuthProvider).currentUser;
    if (user == null) return null;
    final methods = <String>[
      for (final provider in user.providerData)
        switch (provider.providerId) {
          'google.com' => 'Google',
          'password' => 'Email and password',
          _ => '',
        },
    ].where((label) => label.isNotEmpty).toSet().toList();
    return methods.isEmpty ? null : methods.join(', ');
  } catch (_) {
    return null;
  }
});

class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  final name = TextEditingController();
  final birthDate = TextEditingController();
  final contactEmail = TextEditingController();
  final phone = TextEditingController();
  FitNepAccount? account;
  String? savedBirthDate;
  String? error;
  String? loadError;
  bool loading = true;
  bool saving = false;
  bool guardianConfirmed = false;
  bool guardianDialogOpen = false;
  ({String name, String date, String email, String phone, bool guardian})?
  _saved;

  int? get age => ageFromBirthDate(birthDate.text.trim(), DateTime.now());

  bool get _dirty {
    final saved = _saved;
    if (saved == null) return false;
    return name.text.trim() != saved.name ||
        birthDate.text.trim() != saved.date ||
        contactEmail.text.trim() != saved.email ||
        phone.text.trim() != saved.phone ||
        guardianConfirmed != saved.guardian;
  }

  @override
  void initState() {
    super.initState();
    // Show the profile already loaded this session at once, then refresh it.
    // Starting from an empty page every time made the page (and its top bar)
    // jump from a loading state to the profile on each visit.
    final cached = ref.read(ownProfileProvider).value;
    if (cached != null) {
      _applyAccount(cached.data);
      loading = false;
    }
    _load();
  }

  @override
  void dispose() {
    name.dispose();
    birthDate.dispose();
    contactEmail.dispose();
    phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted && account == null) setState(() => loading = true);
    try {
      final profile = await ref.read(ownProfileProvider.notifier).refresh();
      if (mounted) {
        setState(() {
          // Never overwrite details the person started editing meanwhile.
          if (account == null || !_dirty) _applyAccount(profile.data);
          loading = false;
          loadError = null;
          error = null;
        });
      }
    } catch (failure) {
      if (mounted) {
        setState(() {
          loadError = friendlyErrorMessage(
            failure,
            action: 'load your profile',
          );
          loading = false;
        });
      }
    }
  }

  void _applyAccount(Map<String, dynamic> data) {
    final profile = Map<String, dynamic>.from(data['account'] as Map);
    final result = FitNepAccount.fromJson(profile);
    account = result;
    name.text = result.fullName;
    savedBirthDate = profile['date_of_birth'] as String?;
    birthDate.text = savedBirthDate ?? '';
    contactEmail.text = profile['contact_email'] as String? ?? '';
    phone.text = profile['contact_phone'] as String? ?? '';
    guardianConfirmed = profile['guardian_consent_confirmed'] == true;
    _saved = (
      name: name.text.trim(),
      date: birthDate.text.trim(),
      email: contactEmail.text.trim(),
      phone: phone.text.trim(),
      guardian: guardianConfirmed,
    );
  }

  Future<bool> _confirmGuardian() async {
    if (guardianConfirmed || age == null || age! >= 18) return true;
    if (guardianDialogOpen) return false;
    guardianDialogOpen = true;
    final confirmed = await showProfileGuardianConsent(context);
    guardianDialogOpen = false;
    if (!mounted || confirmed != true) return false;
    setState(() => guardianConfirmed = true);
    return true;
  }

  void _birthDateChanged() {
    setState(() {});
    if (age case final years? when years < 18) {
      unawaited(_confirmGuardian());
    }
  }

  /// The same checks the server applies, so mistakes show at once.
  String? _contactError() {
    final email = contactEmail.text.trim();
    if (email.isNotEmpty &&
        (email.length > 254 ||
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email))) {
      return 'Enter a valid contact email.';
    }
    final number = phone.text.trim();
    if (number.isNotEmpty &&
        (number.length > 32 ||
            !RegExp(r'^\+?[0-9 ().-]+$').hasMatch(number) ||
            !RegExp(r'^\d{7,15}$')
                .hasMatch(number.replaceAll(RegExp(r'\D'), '')))) {
      return 'Enter a phone number with 7 to 15 digits.';
    }
    return null;
  }

  Future<void> _save() async {
    if (saving || guardianDialogOpen) return;
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Enter your full name.');
      return;
    }
    final isClient = account?.role == FitNepRole.client;
    final date = birthDate.text.trim();
    if (isClient &&
        (date.isNotEmpty || savedBirthDate != null) &&
        age == null) {
      setState(
        () => error = 'Enter a valid date of birth in YYYY-MM-DD format.',
      );
      return;
    }
    if (isClient) {
      if (_contactError() case final message?) {
        setState(() => error = message);
        return;
      }
    }
    FocusScope.of(context).unfocus();
    if (isClient && !await _confirmGuardian()) return;
    if (!mounted || saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final updated = await ref
          .read(authorizationRepositoryProvider)
          .request(
            'profile/me',
            method: 'PATCH',
            data: {
              'full_name': name.text.trim(),
              if (isClient) ...{
                if (date.isNotEmpty) 'date_of_birth': date,
                'contact_email': _optionalText(contactEmail.text),
                'contact_phone': _optionalText(phone.text),
                'guardian_consent_confirmed': guardianConfirmed,
              },
            },
          );
      if (!mounted) return;
      ref.read(ownProfileProvider.notifier).replace(updated);
      setState(() => _applyAccount(updated));
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Profile updated.')));
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = friendlyErrorMessage(failure, action: 'update your profile');
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = account;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('My profile'),
        // Sign out stays at the top right in every state (loading, loaded,
        // offline). It used to show only until the profile loaded, so it
        // appeared briefly and then disappeared.
        actions: const [DashboardSignOutButton(), TopBackButton()],
      ),
      body: switch ((loading, current)) {
        (true, null) => const FitLoadingState(label: 'Loading your profile'),
        // Appearance and the About, Privacy Policy and Terms pages need no
        // profile data, so they stay available when it cannot load.
        (_, null) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            FitErrorState(
              title: 'Profile unavailable',
              message: loadError ?? 'FitNep could not load your profile.',
              onRetry: _load,
            ),
            const SizedBox(height: 24),
            _app(context),
          ],
        ),
        (_, final FitNepAccount current) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            AccountHeader(account: current),
            const SizedBox(height: 24),
            _personalDetails(context, current),
            if (current.role == FitNepRole.client) ...[
              const SizedBox(height: 24),
              _health(context, current),
              const SizedBox(height: 24),
              _membershipAndPrivacy(context),
              const SizedBox(height: 24),
              NotificationSettings(
                uid: current.id,
                preferences: ref.watch(reminderPreferencesProvider(current.id)),
              ),
            ],
            const SizedBox(height: 24),
            _accountAndSecurity(current),
            const SizedBox(height: 24),
            _app(context),
            const SizedBox(height: 32),
            OutlinedButton.icon(
              key: const Key('account_sign_out'),
              onPressed: saving ? null : () => confirmAndSignOut(context, ref),
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Sign out'),
            ),
          ],
        ),
      },
    );
  }

  Widget _personalDetails(BuildContext context, FitNepAccount current) {
    final isClient = current.role == FitNepRole.client;
    final theme = Theme.of(context);
    return FitSettingsGroup(
      title: 'Personal details',
      description: isClient
          ? 'Your name and contact details. Health details are kept in '
                'Health information.'
          : null,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Sign-in email', style: theme.textTheme.labelLarge),
              const SizedBox(height: 2),
              Text(current.email),
              const SizedBox(height: 16),
              TextField(
                key: const Key('profile_full_name'),
                controller: name,
                enabled: !saving,
                maxLength: 120,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Full name'),
                onChanged: (_) => setState(() {}),
              ),
              if (isClient) ...[
                const SizedBox(height: 12),
                BirthDateField(
                  key: const Key('profile_date_of_birth'),
                  controller: birthDate,
                  enabled: !saving,
                  age: age,
                  onChanged: (_) => _birthDateChanged(),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('profile_contact_email'),
                  controller: contactEmail,
                  enabled: !saving,
                  keyboardType: TextInputType.emailAddress,
                  maxLength: 254,
                  decoration: const InputDecoration(
                    labelText: 'Contact email (optional)',
                    helperText: 'Leave blank to use your sign-in email.',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('profile_phone'),
                  controller: phone,
                  enabled: !saving,
                  keyboardType: TextInputType.phone,
                  maxLength: 32,
                  decoration: const InputDecoration(
                    labelText: 'Phone number (optional)',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    key: const Key('profile_error'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
              if (loadError != null) ...[
                const SizedBox(height: 12),
                Text(loadError!),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: _load,
                    child: const Text('Try again'),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('profile_save'),
                onPressed: saving || !_dirty ? null : _save,
                child: Text(saving ? 'Saving…' : 'Save profile'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _health(BuildContext context, FitNepAccount current) {
    final skipped =
        ref.watch(clientOnboardingStatusProvider(current.id)).value ==
        ClientOnboardingStatus.skipped;
    return FitSettingsGroup(
      title: 'Health',
      children: [
        if (skipped)
          FitSettingsTile(
            icon: Icons.flag_outlined,
            tone: FitTone.warning,
            title: 'Finish setup',
            subtitle: 'Add your height and weight',
            onTap: saving
                ? null
                : () => context.pushNamed(AppRoutes.clientOnboardingName),
          ),
        FitSettingsTile(
          icon: Icons.assignment_outlined,
          title: 'Health information',
          subtitle: 'View or edit your intake, measurements and BMI',
          onTap: saving
              ? null
              : () => context.pushNamed(AppRoutes.intakeEditorName),
        ),
      ],
    );
  }

  Widget _membershipAndPrivacy(BuildContext context) {
    // Shared with the Home tab; it is loaded once per session.
    final purchase = ref.watch(membershipControllerProvider).purchase;
    final membership = purchase == null
        ? 'Packages, membership status and payment history'
        : '${purchase.packageName} • '
              '${purchase.isPending ? 'Payment needed or under review' : purchase.statusLabel}';
    return FitSettingsGroup(
      title: 'Membership and privacy',
      children: [
        FitSettingsTile(
          key: const Key('account_membership'),
          icon: Icons.card_membership_rounded,
          title: 'Membership and payments',
          subtitle: membership,
          onTap: () => context.push(AppRoutes.clientMembership),
        ),
        FitSettingsTile(
          key: const Key('account_privacy'),
          icon: Icons.privacy_tip_outlined,
          title: 'Privacy preferences',
          subtitle: 'Choose what your care team can see',
          onTap: () => context.push(AppRoutes.clientPrivacyPreferences),
        ),
      ],
    );
  }

  Widget _accountAndSecurity(FitNepAccount current) {
    final method = ref.watch(signInMethodProvider);
    // On narrow screens with large text the chip would take the whole row,
    // so it is capped at 40% of the screen width and scaled down to fit. It
    // keeps its natural size whenever it already fits, and the label is
    // never shortened.
    Widget allowed(bool value) => ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.4,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerEnd,
        child: StatusChip(
          label: value ? 'Allowed' : 'Not allowed',
          tone: value ? FitTone.success : FitTone.neutral,
        ),
      ),
    );
    return FitSettingsGroup(
      title: 'Account and security',
      children: [
        FitSettingsTile(
          icon: Icons.verified_user_outlined,
          title: 'Account status',
          subtitle: current.isActive ? 'Active' : 'Inactive',
          tone: current.isActive ? FitTone.success : FitTone.danger,
        ),
        if (method != null)
          FitSettingsTile(
            key: const Key('account_sign_in_method'),
            icon: Icons.key_rounded,
            title: 'Sign-in method',
            subtitle: method,
          ),
        if (current.role == FitNepRole.staff) ...[
          FitSettingsTile(
            key: const Key('account_staff_payments'),
            icon: Icons.payments_outlined,
            title: 'Payment verification',
            trailing: allowed(current.paymentsVerify),
          ),
          FitSettingsTile(
            key: const Key('account_staff_audit'),
            icon: Icons.history_rounded,
            title: 'Audit log access',
            trailing: allowed(current.auditRead),
          ),
          FitSettingsTile(
            key: const Key('account_staff_plan_reviews'),
            icon: Icons.fact_check_outlined,
            title: 'Plan review queue access',
            trailing: allowed(current.plansReview),
          ),
        ],
      ],
    );
  }

  Widget _app(BuildContext context) {
    final mode = ref.watch(themeModeProvider);
    return FitSettingsGroup(
      title: 'App',
      children: [
        FitSettingsTile(
          key: const Key('account_appearance'),
          icon: Icons.palette_outlined,
          title: 'Appearance',
          subtitle: _modeLabel(mode),
          onTap: () => _chooseAppearance(context, mode),
        ),
        FitSettingsTile(
          key: const Key('account_about'),
          icon: Icons.info_outline_rounded,
          title: 'About FitNep',
          onTap: () => context.push(AppRoutes.aboutPath),
        ),
        FitSettingsTile(
          key: const Key('account_privacy_policy'),
          icon: Icons.policy_outlined,
          title: 'Privacy Policy',
          onTap: () => context.push(AppRoutes.privacyPolicyPath),
        ),
        FitSettingsTile(
          key: const Key('account_terms'),
          icon: Icons.description_outlined,
          title: 'Terms and Conditions',
          onTap: () => context.push(AppRoutes.termsPath),
        ),
      ],
    );
  }

  static String _modeLabel(ThemeMode mode) => switch (mode) {
    ThemeMode.system => 'System',
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
  };

  Future<void> _chooseAppearance(BuildContext context, ThemeMode mode) async {
    final selected = await showDialog<ThemeMode>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Appearance'),
        children: [
          RadioGroup<ThemeMode>(
            groupValue: mode,
            onChanged: (value) => Navigator.of(dialogContext).pop(value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in ThemeMode.values)
                  RadioListTile<ThemeMode>(
                    key: Key('appearance_${option.name}'),
                    value: option,
                    title: Text(_modeLabel(option)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (selected != null) {
      ref.read(themeModeProvider.notifier).select(selected);
    }
  }
}

String? _optionalText(String value) =>
    value.trim().isEmpty ? null : value.trim();
