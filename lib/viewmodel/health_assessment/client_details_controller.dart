import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repo/authorization/client_profile_repository.dart';
import '../../repo/packages/package_repository.dart';
import '../../model/packages/package_models.dart';
import '../../model/onboarding/client_onboarding_status.dart';
import '../onboarding/client_onboarding_providers.dart';
import '../../model/health_assessment/client_intake_form.dart';
import '../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../repo/health_assessment/intake_workspace_repository.dart';
import 'client_intake_controller.dart';

final clientDetailsControllerProvider = Provider.autoDispose
    .family<ClientDetailsController, String>(ClientDetailsController.new);

class ClientDetailsController {
  ClientDetailsController(this._ref, this._clientId);

  final Ref _ref;
  final String _clientId;

  Future<ClientProfile> loadProfile() =>
      _ref.read(clientProfileRepositoryProvider).load(_clientId);

  Future<ClientProfile> saveProfile(
    ClientProfileFields fields, {
    required bool guardianConfirmed,
    required bool updateGender,
  }) => _ref
      .read(clientProfileRepositoryProvider)
      .save(
        _clientId,
        fields,
        guardianConfirmed: guardianConfirmed,
        updateGender: updateGender,
      );

  Future<IntakeFormWorkspace> loadWorkspace() =>
      _ref.read(intakeWorkspaceRepositoryProvider).load(_clientId);

  /// The client's current program, used to show the package name instead of a
  /// stored package id. Failures are non-fatal: the form stays editable.
  Future<({String id, String name})?> currentPackage() async {
    try {
      final memberships = await _ref
          .read(packageRepositoryProvider)
          .memberships();
      if (memberships.isEmpty) return null;
      final ranked = [...memberships]
        ..sort((first, second) {
          int rank(PackageMembership membership) => switch (membership.status) {
            MembershipStatus.active => 0,
            MembershipStatus.scheduled => 1,
            MembershipStatus.pending => 2,
            MembershipStatus.expired => 3,
          };
          return rank(first).compareTo(rank(second));
        });
      final package = ranked.first.package;
      return (id: package.id, name: package.name);
    } on Object {
      return null;
    }
  }

  Future<Map<IntakeField, String>> startingMeasurements(
    IntakeFormWorkspace workspace,
  ) async {
    if (workspace.version != 0 || workspace.draftRevision != 0) return const {};
    final ClientOnboardingProgress progress;
    try {
      progress = await _ref.read(
        clientOnboardingProgressProvider(_clientId).future,
      );
    } on Exception {
      return const {};
    }
    return {
      if (progress.heightCm case final height?)
        IntakeField.height: height.toString(),
      if (progress.weightKg case final weight?)
        IntakeField.weight: weight.toString(),
    };
  }

  Future<IntakeFormWorkspace> refreshReadyWorkspace(
    IntakeFormWorkspace base,
  ) async {
    final fresh = await loadWorkspace();
    if (fresh.version != base.version ||
        fresh.draftRevision != base.draftRevision) {
      throw const ClientIntakeException(
        ClientIntakeFailure.conflict,
        'Your saved information changed. Review your latest answers and try again.',
      );
    }
    if (fresh.profileReady != true) {
      throw const ClientIntakeException(
        ClientIntakeFailure.server,
        'FitNep could not confirm your date of birth. Please try again.',
      );
    }
    return fresh;
  }

  Future<IntakeFormWorkspace> saveAnswers(
    IntakeFormChange change, {
    String? requestId,
  }) async {
    final repository = _ref.read(intakeWorkspaceRepositoryProvider);
    if (requestId == null) return repository.saveDraft(_clientId, change);
    final saved = await repository.submit(_clientId, change, requestId);
    if (_ref.mounted) _ref.invalidate(ownClientIntakeProvider(_clientId));
    return saved;
  }

  String newRequestId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
