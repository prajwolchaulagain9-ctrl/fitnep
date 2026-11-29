import 'package:fitnep/features/admin/model/package_entity.dart';
import 'package:fitnep/features/admin/model/package_repository.dart';
import 'package:fitnep/features/admin/view_model/package_management_controller.dart';
import 'package:fitnep/features/packages/view_model/membership_controller.dart';
import 'package:flutter_test/flutter_test.dart';

final emptyPackageCatalogOverride = packageRepositoryProvider.overrideWithValue(
  _Catalog(),
);
final emptyMembershipOverride = membershipControllerProvider.overrideWith(
  _Membership.new,
);

class _Catalog extends Fake implements PackageRepository {
  @override
  Future<List<PackageEntity>> getActivePackages() async => [];
}

class _Membership extends MembershipController {
  @override
  MembershipState build() => const MembershipState();
}
