import 'package:fitnep/consultations/consultation.dart';
import 'package:fitnep/consultations/consultation_repository.dart';
import 'package:fitnep/consultations/consultation_controller.dart';
import 'package:fitnep/consultations/widgets/consultation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Consultation _consultation({
  String status = 'scheduled',
  String? location = 'https://meet.example.test/room',
  String? dietitianName = 'Dr. Sita Sharma',
  String scheduledAt = '2027-01-05T10:30:00.000Z',
}) => Consultation.fromJson({
  'id': 'consultation-1',
  'client_id': 'client-1',
  'dietitian_id': 'dietitian-1',
  'dietitian_name': dietitianName,
  'scheduled_at': scheduledAt,
  'duration_minutes': 30,
  'mode': 'video',
  'location': location,
  'notes': 'Bring your intake notes.',
  'status': status,
});

void main() {
  testWidgets(
    "Given no consultation exists, when the care team schedules one, then they can schedule it",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clientConsultationsProvider.overrideWith(
              (ref, clientId) async => [],
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConsultationCard(
                  clientId: 'client-1',
                  manage: true,
                  assigned: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'No consultation is scheduled. Pick a time once the intake is ready.',
        ),
        findsOneWidget,
      );
      expect(find.text('Schedule consultation'), findsOneWidget);
    },
  );

  group('the care team changes a consultation', () {
    // Completing a consultation can unlock the diet plan and cancelling removes
    // the appointment, so neither may happen by accident or twice.
    testWidgets(
      'Given a scheduled consultation, when the care team confirms cancellation or completion, then the change runs once',
      (tester) async {
        for (final (status, date, button, keep, confirm, change) in [
          (
            'scheduled',
            '2020-01-05T10:30:00.000Z',
            'Mark completed',
            'Keep it scheduled',
            'Mark completed',
            'completed',
          ),
          (
            'scheduled',
            '2099-01-05T10:30:00.000Z',
            'Cancel',
            'Keep it',
            'Cancel consultation',
            'cancelled',
          ),
        ]) {
          final repository = _Consultations([
            _consultation(status: status, scheduledAt: date),
          ]);
          await _openManaged(tester, repository);
          await tester.tap(find.text(button));
          await tester.pumpAndSettle();
          await tester.tap(find.text(keep));
          await tester.pumpAndSettle();
          expect(repository.changes, isEmpty);

          await tester.tap(find.text(button));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, confirm));
          await tester.pumpAndSettle();
          expect(repository.changes, [
            [
              'consultation-1',
              {'status': change},
            ],
          ]);
          expect(find.text('Consultation saved.'), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  });
}

Future<void> _openManaged(WidgetTester tester, _Consultations repository) =>
    tester
        .pumpWidget(
          ProviderScope(
            overrides: [
              consultationRepositoryProvider.overrideWithValue(repository),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: ConsultationCard(
                    clientId: 'client-1',
                    manage: true,
                    assigned: true,
                  ),
                ),
              ),
            ),
          ),
        )
        .then((_) => tester.pumpAndSettle());

class _Consultations extends Fake implements ConsultationRepository {
  _Consultations(this.items);

  final List<Consultation> items;
  final changes = <List<Object>>[];

  @override
  Future<List<Consultation>> clientConsultations(String clientId) async =>
      items;

  @override
  Future<Consultation> scheduleConsultation({
    required String clientId,
    required Map<String, dynamic> body,
  }) async {
    changes.add([clientId, body]);
    return _consultation();
  }

  @override
  Future<Consultation> completeConsultation(
    String consultationId, {
    String? notes,
  }) async {
    changes.add([
      consultationId,
      {'status': 'completed'},
    ]);
    return _consultation();
  }

  @override
  Future<Consultation> updateConsultation(
    String consultationId,
    Map<String, dynamic> body,
  ) async {
    changes.add([consultationId, body]);
    return _consultation();
  }
}
