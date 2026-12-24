import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/shared/role_menu.dart';
import 'package:fitnep/view/consultations/pages/dietitian_consultation_agenda_page.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Firestore extends Fake implements FirebaseFirestore {}

class _AgendaApi extends AuthorizationRepository {
  _AgendaApi(this.items)
    : super(Dio(BaseOptions(baseUrl: 'https://fitnep.test/')), _Firestore());

  final List<Map<String, dynamic>> items;
  final patches = <Map<String, dynamic>>[];
  Object? failure;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (failure case final error?) throw error;
    if (method == 'PATCH' && path.startsWith('consultations/')) {
      patches.add({'path': path, ...?data});
      final id = Uri.decodeComponent(path.split('/').last);
      final index = items.indexWhere((item) => item['id'] == id);
      items[index] = {
        ...items[index],
        'status': 'completed',
        'completed_at': DateTime.now().toUtc().toIso8601String(),
      };
      return {'consultation': items[index]};
    }
    if (path == 'dietitian/consultations') {
      return {'consultations': items};
    }
    throw const AuthorizationFailure('Unavailable in this isolated UI test.');
  }
}

Map<String, dynamic> _consultation({
  required String id,
  required String clientName,
  required String status,
  required DateTime scheduledAt,
  String? location = 'https://meet.example.test/room',
}) => {
  'id': id,
  'client_id': 'client-$id',
  'client_name': clientName,
  'dietitian_id': 'dietitian-1',
  'dietitian_name': 'Dr. Sita Sharma',
  'scheduled_at': scheduledAt.toUtc().toIso8601String(),
  'duration_minutes': 30,
  'mode': 'video',
  'location': location,
  'notes': null,
  'status': status,
};

Widget _page(_AgendaApi api) => ProviderScope(
  overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
  child: const MaterialApp(home: DietitianConsultationAgendaPage()),
);

void main() {
  testWidgets(
    "Given the consultation agenda, when it opens, then consultations are grouped into upcoming, completed, and cancelled",
    (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final api = _AgendaApi([
        _consultation(
          id: 'upcoming',
          clientName: 'Asha Client',
          status: 'scheduled',
          scheduledAt: now.add(const Duration(days: 2)),
        ),
        _consultation(
          id: 'completed',
          clientName: 'Bikash Client',
          status: 'completed',
          scheduledAt: now.subtract(const Duration(days: 2)),
        ),
        _consultation(
          id: 'cancelled',
          clientName: 'Chandra Client',
          status: 'cancelled',
          scheduledAt: now.subtract(const Duration(days: 1)),
        ),
      ]);

      await tester.pumpWidget(_page(api));
      await tester.pumpAndSettle();

      expect(find.text('Upcoming (1)'), findsOneWidget);
      expect(find.text('Completed (1)'), findsOneWidget);
      expect(find.text('Cancelled (1)'), findsOneWidget);
      expect(find.text('Asha Client'), findsOneWidget);
      expect(find.text('Bikash Client'), findsOneWidget);
      expect(find.text('Chandra Client'), findsOneWidget);
      expect(find.text('Completed'), findsWidgets);
      expect(find.byType(SelectableText), findsNWidgets(3));
      for (final link in tester.widgetList<SelectableText>(
        find.byType(SelectableText),
      )) {
        expect(link.data, 'https://meet.example.test/room');
      }
      // A future appointment cannot be completed before it has started.
      expect(find.text('Mark completed'), findsNothing);
    },
  );

  testWidgets(
    "Given a scheduled consultation, when staff mark it completed, then the agenda refreshes",
    (tester) async {
      final api = _AgendaApi([
        _consultation(
          id: 'upcoming',
          clientName: 'Asha Client',
          status: 'scheduled',
          // A past-due appointment has started and can be completed.
          scheduledAt: DateTime.now().subtract(const Duration(hours: 1)),
        ),
      ]);
      await tester.pumpWidget(_page(api));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Mark completed'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Mark completed'));
      await tester.pumpAndSettle();

      expect(api.patches.single['path'], 'consultations/upcoming');
      expect(api.patches.single['status'], 'completed');
      expect(find.text('Consultation marked completed.'), findsOneWidget);
      expect(find.text('Completed (1)'), findsOneWidget);
      expect(find.text('Upcoming (1)'), findsNothing);
    },
  );

  testWidgets(
    "Given the agenda cannot load, when the error shows, then an unavailable state is shown",
    (tester) async {
      final api = _AgendaApi([])
        ..failure = const AuthorizationFailure(
          'You do not have permission to access this feature.',
        );
      await tester.pumpWidget(_page(api));
      await tester.pumpAndSettle();

      expect(find.text('Agenda unavailable'), findsOneWidget);
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
    },
  );

  test("Given a non-dietitian, when they try to open the consultation agenda, then only dietitians can open it", () {
    expect(
      const AuthorizationService(FitNepRole.dietitian)
          .hasPermission('view_consultation_agenda'),
      isTrue,
    );
    for (final role in [
      FitNepRole.client,
      FitNepRole.staff,
      FitNepRole.admin,
    ]) {
      expect(
        AuthorizationService(role).hasPermission('view_consultation_agenda'),
        isFalse,
        reason: role.label,
      );
    }
    expect(
      permissionForRoute(AppRoutes.dietitianConsultations),
      'view_consultation_agenda',
    );
    expect(
      menusForRole(FitNepRole.dietitian).map((item) => item.label),
      contains('Consultation agenda'),
    );
    expect(
      menusForRole(FitNepRole.admin).map((item) => item.label),
      isNot(contains('Consultation agenda')),
    );
  });
}
