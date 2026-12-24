import 'package:fitnep/model/consultations/consultation.dart';
import 'package:fitnep/viewmodel/consultations/consultation_controller.dart';
import 'package:fitnep/view/consultations/widgets/consultation_card.dart';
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
  test("Given a consultation payload, when it is parsed, then the consultation and both enum mappings are parsed", () {
    final consultation = Consultation.fromJson({
      'id': 'consultation-1',
      'client_id': 'client-1',
      'dietitian_id': null,
      'scheduled_at': '2027-01-05T10:30:00.000Z',
      'duration_minutes': 45,
      'mode': 'in_person',
      'location': 'FitNep Clinic',
      'notes': null,
      'status': 'scheduled',
    });

    expect(consultation.id, 'consultation-1');
    expect(consultation.mode, ConsultationMode.inPerson);
    expect(consultation.status, ConsultationStatus.scheduled);
    expect(consultation.durationMinutes, 45);
    expect(consultation.location, 'FitNep Clinic');
    expect(consultation.scheduledAt.toUtc(), DateTime.utc(2027, 1, 5, 10, 30));
    expect(ConsultationMode.fromApi('unexpected'), ConsultationMode.video);
    expect(
      ConsultationStatus.fromApi('unexpected'),
      ConsultationStatus.scheduled,
    );
  });

  test("Given an agenda payload with client name and completion audit fields, when it is parsed, then those fields are read", () {
    final consultation = Consultation.fromJson({
      'id': 'consultation-1',
      'client_id': 'client-1',
      'client_name': ' Asha Client ',
      'dietitian_id': 'dietitian-1',
      'dietitian_name': 'Dr. Sita Sharma',
      'scheduled_at': '2027-01-05T10:30:00.000Z',
      'duration_minutes': 30,
      'mode': 'video',
      'location': null,
      'notes': null,
      'status': 'completed',
      'completed_at': '2027-01-05T11:00:00.000Z',
    });

    expect(consultation.clientName, 'Asha Client');
    expect(consultation.status, ConsultationStatus.completed);
    expect(consultation.completedAt, DateTime.utc(2027, 1, 5, 11));
    expect(_consultation().clientName, isNull);
    expect(_consultation().completedAt, isNull);
  });

  test("Given a consultation instant, when it is parsed, then it stays in UTC and exposes Nepal time", () {
    final consultation = _consultation(scheduledAt: '2027-01-04T18:30:00.000Z');

    expect(consultation.scheduledAt, DateTime.utc(2027, 1, 4, 18, 30));
    expect(consultation.nepalScheduledAt, DateTime.utc(2027, 1, 5, 0, 15));
  });

  test("Given a meeting link or place text, when it is parsed, then only http meeting links are links and free text stays a place", () {
    expect(_consultation().meetingLink, 'https://meet.example.test/room');
    expect(_consultation(location: 'FitNep Clinic').meetingLink, isNull);
    expect(_consultation(location: 'FitNep Clinic').place, 'FitNep Clinic');
    expect(_consultation(location: null).meetingLink, isNull);
    expect(_consultation(location: null).place, isNull);
  });

  test("Given a malformed consultation payload, when it is parsed, then it is rejected", () {
    expect(
      () => Consultation.fromJson({'id': 'only-an-id'}),
      throwsFormatException,
    );
    expect(
      () => Consultation.fromJson({
        'id': 'consultation-1',
        'client_id': 'client-1',
        'scheduled_at': 'not-a-date',
        'duration_minutes': 30,
        'status': 'scheduled',
      }),
      throwsFormatException,
    );
  });

  testWidgets(
    "Given a scheduled consultation, when a client views it, then they see it without scheduling actions",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ownConsultationsProvider.overrideWith(
              (ref, clientId) async => [_consultation()],
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConsultationCard(clientId: 'client-1'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Consultation'), findsOneWidget);
      expect(find.text('Upcoming'), findsOneWidget);
      expect(find.text('Video call'), findsOneWidget);
      expect(find.text('Bring your intake notes.'), findsOneWidget);
      expect(find.text('Dr. Sita Sharma'), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        'https://meet.example.test/room',
      );
      expect(find.textContaining('NPT'), findsOneWidget);
      expect(find.text('Schedule consultation'), findsNothing);
      expect(find.text('Reschedule'), findsNothing);
    },
  );

  testWidgets(
    "Given a consultation with a missing meeting link, when a client views it, then the link is unavailable",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ownConsultationsProvider.overrideWith(
              (ref, clientId) async => [_consultation(location: null)],
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConsultationCard(clientId: 'client-1'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Meeting link not shared yet'), findsOneWidget);
      expect(find.text('Dr. Sita Sharma'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a consultation across a UTC date boundary, when its date shows, then it shows the Nepal date",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ownConsultationsProvider.overrideWith(
              (ref, clientId) async => [
                _consultation(scheduledAt: '2027-01-04T18:30:00.000Z'),
              ],
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConsultationCard(clientId: 'client-1'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('January 5, 2027'), findsOneWidget);
      expect(find.textContaining('12:15 AM'), findsOneWidget);
    },
  );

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

  testWidgets(
    "Given a cancelled consultation, when upcoming consultations show, then the cancelled one is not offered",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ownConsultationsProvider.overrideWith(
              (ref, clientId) async => [_consultation(status: 'cancelled')],
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConsultationCard(clientId: 'client-1'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Upcoming'), findsNothing);
    },
  );
}
