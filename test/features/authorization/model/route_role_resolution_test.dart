import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> account(Object? role) => {
  'id': 'client-a',
  'role': role,
  'account_status': 'active',
  'full_name': 'Current User',
  'email': 'a@example.test',
  'created_at': '2026-11-22T00:00:00Z',
  'updated_at': '2026-11-22T00:00:00Z',
};
void main() {
  test("Given canonical server account roles, when routes resolve, then the roles determine the four dashboards", () {
    for (final role in FitNepRole.values) {
      expect(FitNepAccount.fromJson(account(role.name)).role, role);
      expect(dashboardForRole(role), contains(role.name));
    }
  });
  test("Given a missing, malformed, or multiple role values, when routes resolve, then access fails closed", () {
    for (final role in [
      null,
      '',
      'owner',
      ' STAFF ',
      1,
      ['client', 'admin'],
    ]) {
      expect(
        () => FitNepAccount.fromJson(account(role)),
        throwsFormatException,
      );
    }
  });
  test("Given nonadmin roles, when permissions resolve, then they cannot gain administrative permissions", () {
    for (final role in [
      FitNepRole.client,
      FitNepRole.staff,
      FitNepRole.dietitian,
    ]) {
      final authorization = AuthorizationService(role);
      expect(authorization.hasPermission('manage_staff_accounts'), isFalse);
      expect(authorization.hasPermission('manage_user_roles'), isFalse);
    }
  });
  test("Given each account role, when route permission resolves, then only clients can open the Meals screen", () {
    final permission = permissionForRoute(AppRoutes.clientMeals);
    expect(permission, permissionForRoute(AppRoutes.clientHome));
    for (final role in FitNepRole.values) {
      expect(
        AuthorizationService(role).hasPermission(permission!),
        role == FitNepRole.client,
      );
    }
  });
}
