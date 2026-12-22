import 'package:fitnep/model/admin/package_entity.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/model/packages/package_models.dart';
import 'package:fitnep/model/packages/payment_models.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// An admin-facing API fake that records every path it is asked for.
class AdminApi extends Fake implements AuthorizationRepository {
  AdminApi({this.role = 'admin', this.paymentsVerify = false});

  final String role;
  final bool paymentsVerify;
  final paths = <String>[];

  static Map<String, dynamic> account(
    String role, {
    String id = 'admin-1',
    String name = 'Sita Karki',
    bool paymentsVerify = false,
    String status = 'active',
  }) => {
    'id': id,
    'role': role,
    'account_status': status,
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
    'full_name': name,
    'email': '${id.replaceAll('-', '.')}@example.test',
    'payments_verify': paymentsVerify,
  };

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    paths.add(path);
    if (path == 'profile/me') {
      return {'account': account(role, paymentsVerify: paymentsVerify)};
    }
    if (path == 'admin/audit-events') {
      return {
        'events': [
          {
            'id': 'event-1',
            'action': 'plan.approved',
            'actor_name': 'Sita Karki Administrator With Long Name',
            'actor_id': 'admin-1',
            'actor_role': 'admin',
            'outcome': 'succeeded',
            'target_type': 'plan',
            'target_id': 'plan-1',
            'occurred_at': '2026-12-01T05:00:00Z',
          },
          {
            'id': 'event-2',
            'action': 'access.denied',
            'actor_id': 'staff-1',
            'outcome': 'denied',
            'target_type': 'api',
            'target_id': 'admin_features',
            'occurred_at': '2026-12-01T06:00:00Z',
          },
        ],
        'next_cursor': null,
      };
    }
    if (path.endsWith('/consultations')) return {'consultations': const []};
    if (path.endsWith('/onboarding')) return {'onboarding': null};
    return <String, dynamic>{};
  }

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    paths.add(path);
    if (path != 'admin/users') return const [];
    return [
      account('admin', name: 'Sita Karki'),
      account(
        'staff',
        id: 'staff-1',
        name: 'Ram Bahadur Shrestha Long Name',
        paymentsVerify: true,
      ),
      account('dietitian', id: 'dietitian-1', name: 'Dt. Pratik Ojha'),
      account(
        'client',
        id: 'client-9',
        name: 'Asha Sharma',
        status: 'inactive',
      ),
    ];
  }
}

FitNepAccount adminAccount([FitNepRole role = FitNepRole.admin]) =>
    FitNepAccount.fromJson(AdminApi.account(role.name));

PackagePayment pendingPayment(String id, DateTime createdAt) => PackagePayment(
  id: id,
  membershipId: 'membership-$id',
  clientName: 'Client $id with a very long display name',
  package: const PackageOption(
    id: 'package-1',
    name: 'Three Month Weight Management Program',
    durationDays: 90,
    durationMonths: 3,
    priceNpr: 15000,
    features: ['Consultations'],
  ),
  amountNpr: 15000,
  reference: 'REF-$id',
  qrPayload: 'qr-$id',
  status: PaymentStatus.pending,
  createdAt: createdAt,
);

PackageEntity activePackage(String id) => PackageEntity(
  id: id,
  name: 'Package $id',
  durationMonths: 3,
  price: 15000,
  featureDescription: 'Consultations',
  isActive: true,
  createdAt: DateTime.utc(2026),
);
