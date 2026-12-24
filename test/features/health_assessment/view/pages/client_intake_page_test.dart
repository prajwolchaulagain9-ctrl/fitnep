import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/repo/health_assessment/client_intake_remote_datasource.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/repo/health_assessment/client_intake_repository.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/view/health_assessment/pages/client_intake_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    "Given an intake form, when a dietitian marks it reviewed, then the intake is marked reviewed",
    (tester) async {
      final repository = _FakeClientIntakeRepository();
      await _pumpPage(tester, repository);
      expect(find.text('Waist cm'), findsOneWidget);

      final action = find.widgetWithText(FilledButton, 'Mark as reviewed');
      await tester.scrollUntilVisible(action, 300);
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Mark reviewed'));
      await tester.pumpAndSettle();

      expect(repository.lastAction, ClientIntakeReviewAction.reviewed);
      expect(repository.lastExpectedRevision, 0);
      expect(repository.current.status, ClientIntakeStatus.reviewed);
      expect(find.text('Reviewed'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a client intake, when it opens, then legacy extra measurements are hidden",
    (tester) async {
      final repository = _FakeClientIntakeRepository();
      await _pumpPage(tester, repository, own: true);
      expect(find.text('Height'), findsOneWidget);
      expect(find.text('Waist cm'), findsNothing);
    },
  );

  testWidgets(
    "Given missing information, when a dietitian requests and saves it, then the missing information is saved",
    (tester) async {
      final repository = _FakeClientIntakeRepository();
      await _pumpPage(tester, repository);

      final action = find.widgetWithText(
        OutlinedButton,
        'Request missing information',
      );
      await tester.scrollUntilVisible(action, 300);
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField),
        'Please provide the current medication dosage.',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Send request'));
      await tester.pumpAndSettle();

      expect(
        repository.lastAction,
        ClientIntakeReviewAction.missingInformation,
      );
      expect(
        repository.lastNote,
        'Please provide the current medication dosage.',
      );
      expect(
        repository.current.status,
        ClientIntakeStatus.informationRequested,
      );
      expect(find.text('Pending information'), findsOneWidget);
      expect(
        find.text('Please provide the current medication dosage.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given unclear information, when a dietitian requests clarification, then the clarification request is saved",
    (tester) async {
      final repository = _FakeClientIntakeRepository();
      await _pumpPage(tester, repository);

      final action = find.widgetWithText(
        OutlinedButton,
        'Request clarification',
      );
      await tester.scrollUntilVisible(action, 300);
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField),
        'Please clarify the reported allergy reaction.',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Send request'));
      await tester.pumpAndSettle();

      expect(
        repository.lastAction,
        ClientIntakeReviewAction.clarificationRequested,
      );
      expect(
        repository.current.status,
        ClientIntakeStatus.informationRequested,
      );
      expect(find.text('Pending information'), findsOneWidget);
      expect(
        find.text('Clarification has been requested from the client.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given a review conflict, when the conflict returns, then the newer submission reloads",
    (tester) async {
      final repository = _FakeClientIntakeRepository()
        ..replacement = const ClientIntake(
          clientId: 'client-1',
          version: 2,
          reviewRevision: 0,
          allergies: ['Shellfish'],
          medicalConditions: [],
          sections: [],
          submittedAt: null,
          updatedAt: null,
        );
      await _pumpPage(tester, repository);
      final action = find.widgetWithText(FilledButton, 'Mark as reviewed');
      await tester.scrollUntilVisible(action, 300);
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Mark reviewed'));
      await tester.pumpAndSettle();

      expect(repository.lastExpectedVersion, 1);
      expect(repository.lastExpectedRevision, 0);
      expect(
        find.text('This intake changed. Review the latest version.'),
        findsOneWidget,
      );
      expect(find.text('Shellfish'), findsOneWidget);
      expect(find.text('Peanuts'), findsNothing);
    },
  );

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
