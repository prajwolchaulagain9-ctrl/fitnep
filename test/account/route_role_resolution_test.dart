import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/account/models/role_permissions.dart';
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
  // An unreadable role must never fall back to a default. Refusing the account
  // is the only safe answer.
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
  // Only admins may create staff accounts or change roles. Anyone else could
  // give themselves access.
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
}
