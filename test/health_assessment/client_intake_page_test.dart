import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/health_assessment/data/client_intake_remote_datasource.dart';
import 'package:fitnep/health_assessment/models/client_intake.dart';
import 'package:fitnep/health_assessment/data/client_intake_repository.dart';
import 'package:fitnep/health_assessment/providers/client_intake_controller.dart';
import 'package:fitnep/health_assessment/screens/client_intake_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Hiding only new data is not enough: allergies already on screen must
  // disappear as well.
  testWidgets(
    "Given consent is withdrawn, when revalidation runs, then intake details are removed",
    (tester) async {
      final repository = _FakeClientIntakeRepository();
      await _pumpPage(tester, repository);
      expect(find.text('Peanuts'), findsOneWidget);
      repository.accessWithdrawn = true;
      await tester.tap(find.byTooltip('Refresh intake'));
      await tester.pumpAndSettle();
      expect(
        find.text('You do not have access to this intake.'),
        findsOneWidget,
      );
      expect(find.text('Peanuts'), findsNothing);
    },
  );
}

Future<void> _pumpPage(
  WidgetTester tester,
  _FakeClientIntakeRepository repository, {
  bool own = false,
}) async {
  tester.view.physicalSize = const Size(1080, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        clientIntakeRepositoryProvider.overrideWithValue(repository),
        if (own)
          ownClientIntakeProvider('client-1')
              .overrideWith((ref) async => repository.current),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: ClientIntakePage(
          clientId: 'client-1',
          viewerId: own ? 'client-1' : 'dietitian-1',
          readOnly: own,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _FakeClientIntakeRepository implements ClientIntakeRepository {
  ClientIntakeReviewAction? lastAction;
  int? lastExpectedVersion;
  int? lastExpectedRevision;
  String? lastNote;
  ClientIntake? replacement;
  bool accessWithdrawn = false;
  ClientIntake current = const ClientIntake(
    clientId: 'client-1',
    reviewRevision: 0,
    allergies: ['Peanuts'],
    medicalConditions: ['Type 2 diabetes'],
    sections: [
      ClientIntakeSection(
        title: 'Health information',
        fields: [
          ClientIntakeField(label: 'Height', value: '168 cm'),
          ClientIntakeField(label: 'Waist cm', value: '78'),
        ],
      ),
    ],
    submittedAt: null,
    updatedAt: null,
  );

  @override
  Future<ClientIntake> getAssignedClientIntake(String clientId) async {
    if (accessWithdrawn) {
      throw const ClientIntakeException(
        ClientIntakeFailure.forbidden,
        'You do not have access to this intake.',
      );
    }
    return current;
  }

  @override
  Future<ClientIntake> updateReview({
    required String clientId,
    required ClientIntakeReviewAction action,
    String? note,
    int? expectedVersion,
    int? expectedReviewRevision,
  }) async {
    lastAction = action;
    lastNote = note;
    lastExpectedVersion = expectedVersion;
    lastExpectedRevision = expectedReviewRevision;
    if (replacement case final newer?) {
      current = newer;
      throw const ClientIntakeException(
        ClientIntakeFailure.conflict,
        'This intake changed. Review the latest version.',
      );
    }
    current = ClientIntake(
      clientId: current.clientId,
      version: current.version,
      reviewRevision: (current.reviewRevision ?? 0) + 1,
      allergies: current.allergies,
      medicalConditions: current.medicalConditions,
      sections: current.sections,
      submittedAt: current.submittedAt,
      updatedAt: current.updatedAt,
      status: action == ClientIntakeReviewAction.reviewed
          ? ClientIntakeStatus.reviewed
          : ClientIntakeStatus.informationRequested,
      reviewAction: action,
      reviewNote: note,
      reviewUpdatedAt: DateTime(2026, 11, 25, 10),
    );
    return current;
  }
}
