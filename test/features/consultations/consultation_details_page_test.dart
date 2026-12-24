import 'dart:async';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/consultations/consultation.dart';
import 'package:fitnep/viewmodel/consultations/consultation_controller.dart';
import 'package:fitnep/view/consultations/pages/consultation_details_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Consultation _consultation() => Consultation.fromJson({
  'id': 'consultation-1',
  'client_id': 'client-1',
  'dietitian_id': 'dietitian-1',
  'dietitian_name': 'Dr. Sita Sharma',
  'scheduled_at': '2027-01-04T18:30:00.000Z',
  'duration_minutes': 45,
  'mode': 'video',
  'location': 'https://meet.example.test/room',
  'notes': null,
  'status': 'scheduled',
});

Widget _page({required Future<Consultation> Function() load}) => ProviderScope(
  overrides: [
    consultationProvider.overrideWith((ref, consultationId) => load()),
  ],
  child: const MaterialApp(
    home: ConsultationDetailsPage(consultationId: 'consultation-1'),
  ),
);

void main() {
  testWidgets(
    "Given a consultation notification, when the details page opens, then it shows the consultation",
    (tester) async {
      await tester.pumpWidget(_page(load: () async => _consultation()));
      await tester.pumpAndSettle();

      expect(find.text('Consultation'), findsWidgets);
      expect(find.text('Upcoming'), findsOneWidget);
      expect(find.text('Dr. Sita Sharma'), findsOneWidget);
      expect(find.textContaining('January 5, 2027'), findsOneWidget);
      expect(find.textContaining('12:15 AM'), findsOneWidget);
      expect(find.textContaining('45 min NPT'), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text('Schedule consultation'), findsNothing);
      expect(find.text('Reschedule'), findsNothing);
    },
  );

  testWidgets(
    "Given an inaccessible consultation, when the details page opens, then it shows an unavailable state",
    (tester) async {
      await tester.pumpWidget(
        _page(
          load: () async => throw const AuthorizationFailure(
            'You do not have permission to access this feature.',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Consultation unavailable'), findsOneWidget);
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Go back'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a consultation being fetched, when the details page loads, then it shows a loading state",
    (tester) async {
      await tester.pumpWidget(
        _page(load: () => Completer<Consultation>().future),
      );
      await tester.pump();

      expect(find.text('Loading consultation...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    },
  );
}
