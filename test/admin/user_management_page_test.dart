import 'package:fitnep/account/models/role_permissions.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/admin/screens/user_management_page.dart';
import 'package:fitnep/account/providers/route_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<_Accounts> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final accounts = _Accounts();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authorizationRepositoryProvider.overrideWithValue(accounts),
          routeSessionProvider.overrideWith(
            (ref) async => (
              uid: 'admin-1',
              role: FitNepRole.admin,
              auditRead: true,
              paymentsVerify: true,
              plansReview: true,
            ),
          ),
        ],
        child: const MaterialApp(home: UserManagementPage()),
      ),
    );
    await tester.pumpAndSettle();
    return accounts;
  }

  // These switches lock people out or open payments and plan reviews, so a slip
  // of the finger must change nothing, and one switch must not change another.
  testWidgets(
    'Given a named permission, when an admin confirms the change, then only that permission changes',
    (tester) async {
      final accounts = await open(tester);
      for (final (control, question, change) in [
        (
          'Account active',
          "Deactivate Sita Staff's account?",
          {'account_status': 'inactive'},
        ),
        (
          'Can verify payments',
          'Give payment verification access for Sita Staff?',
          {'payments_verify': true},
        ),
        (
          'Plan review queue access',
          'Give plan review queue access for Sita Staff?',
          {'plans_review': true},
        ),
      ]) {
        // The list starts with the staff member.
        final toggle = find.widgetWithText(SwitchListTile, control).first;
        accounts.changes.clear();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.text(question), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(accounts.changes, isEmpty, reason: control);

        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(accounts.changes, [
          ['PATCH', 'admin/users/staff-1', change],
        ]);
      }
    },
  );
}

class _Accounts extends Fake implements AuthorizationRepository {
  final changes = <List<Object?>>[];

  static Map<String, dynamic> _user(
    String id,
    String name,
    String role, {
    String status = 'active',
  }) => {
    'id': id,
    'full_name': name,
    'email': '$id@example.test',
    'role': role,
    'account_status': status,
    'created_at': '2026-12-01T04:00:00.000Z',
    'updated_at': '2026-12-01T04:00:00.000Z',
  };

  static final _users = [
    _user('staff-1', 'Sita Staff', 'staff'),
    _user('staff-2', 'Gone Staff', 'staff', status: 'inactive'),
    _user('dietitian-1', 'Diya Dietitian', 'dietitian'),
    _user('client-1', 'Asha Client', 'client'),
  ];

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => [
    for (final user in _users)
      if (query == null || user['role'] == query['role']) user,
  ];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (method != 'GET') changes.add([method, path, data]);
    return {
      'assignment': {
        'dietitian_id': 'dietitian-1',
        'staff_ids': ['staff-2'],
      },
    };
  }
}
