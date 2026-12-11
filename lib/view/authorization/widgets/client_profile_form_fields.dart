import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../onboarding/widgets/journey_step_heading.dart';
import 'birth_date_field.dart';

enum ClientProfileField { name, birthDate, email, phone }

typedef ClientProfileFieldError = ({ClientProfileField field, String message});

class ClientProfileFormFields extends StatelessWidget {
  const ClientProfileFormFields({
    super.key,
    required this.journey,
    required this.signInEmail,
    required this.name,
    required this.birthDate,
    required this.email,
    required this.phone,
    required this.age,
    required this.gender,
    required this.guardianConfirmed,
    required this.enabled,
    required this.onChanged,
    required this.onBirthDateChanged,
    required this.onGenderChanged,
    required this.fieldKeys,
    this.fieldError,
  });

  final bool journey;
  final String signInEmail;
  final TextEditingController name, birthDate, email, phone;
  final int? age;
  final String gender;
  final bool guardianConfirmed, enabled;
  final ValueChanged<ClientProfileField> onChanged;
  final ValueChanged<String> onBirthDateChanged, onGenderChanged;
  final Map<ClientProfileField, GlobalKey> fieldKeys;
  final ClientProfileFieldError? fieldError;

  String? _errorFor(ClientProfileField field) =>
      fieldError?.field == field ? fieldError?.message : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (journey)
          const JourneyStepHeading(
            icon: Icons.person_outline_rounded,
            title: 'A little about you',
            description: 'We use your date of birth to calculate your age.',
          ),
        if (!journey) ...[
          Semantics(
            header: true,
            child: Text('Personal details', style: theme.textTheme.titleLarge),
          ),
          const SizedBox(height: 6),
          Text('Sign-in email', style: theme.textTheme.labelMedium),
          Text(signInEmail, style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 12),
        TextFormField(
          key: fieldKeys[ClientProfileField.name],
          controller: name,
          enabled: enabled,
          maxLength: 120,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: 'Full name',
            hintText: 'e.g. Asha Sharma',
            prefixIcon: const Icon(Icons.person_outline),
            errorText: _errorFor(ClientProfileField.name),
            errorMaxLines: 3,
            counterText: '',
          ),
          onChanged: (_) => onChanged(ClientProfileField.name),
        ),
        const SizedBox(height: 12),
        BirthDateField(
          key: fieldKeys[ClientProfileField.birthDate],
          controller: birthDate,
          enabled: enabled,
          age: age,
          errorText: _errorFor(ClientProfileField.birthDate),
          onChanged: onBirthDateChanged,
        ),
        if (GoRouter.maybeOf(context) != null && (journey || (age ?? 18) < 18))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: enabled
                  ? () => context.pushNamed(AppRoutes.privacyPolicy)
                  : null,
              icon: const Icon(Icons.privacy_tip_outlined),
              label: const Text('Read privacy policy'),
            ),
          ),
        if ((age ?? 18) < 18)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              guardianConfirmed
                  ? 'Guardian consent confirmed'
                  : 'Parent or guardian consent required',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 14),
        Text(
          'Gender (optional)',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in const [
              'Woman',
              'Man',
              'Non-binary',
              'Another identity',
              'Prefer not to say',
            ])
              ChoiceChip(
                label: Text(option),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                selected: gender == option,
                onSelected: enabled
                    ? (selected) => onGenderChanged(selected ? option : '')
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (journey) ...[
          Text('Sign-in email', style: theme.textTheme.labelMedium),
          Text(signInEmail, style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
        ],
        TextFormField(
          key: fieldKeys[ClientProfileField.email],
          controller: email,
          enabled: enabled,
          maxLength: 254,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'Contact email (optional)',
            hintText: 'e.g. asha@example.com',
            helperText: journey
                ? 'Leave blank to use your sign-in email.'
                : null,
            helperMaxLines: 2,
            prefixIcon: const Icon(Icons.mail_outline),
            errorText: _errorFor(ClientProfileField.email),
            errorMaxLines: 3,
            counterText: '',
          ),
          onChanged: (_) => onChanged(ClientProfileField.email),
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: fieldKeys[ClientProfileField.phone],
          controller: phone,
          enabled: enabled,
          maxLength: 32,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(
            labelText: 'Phone number (optional)',
            hintText: 'e.g. +977 9800000000',
            prefixIcon: const Icon(Icons.phone_outlined),
            errorText: _errorFor(ClientProfileField.phone),
            errorMaxLines: 3,
            counterText: '',
          ),
          onChanged: (_) => onChanged(ClientProfileField.phone),
        ),
      ],
    );
  }
}
