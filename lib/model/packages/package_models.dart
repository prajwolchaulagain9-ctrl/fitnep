class PackageOption {
  const PackageOption({
    required this.id,
    required this.name,
    required this.durationDays,
    required this.priceNpr,
    required this.features,
    this.durationMonths,
  });
  final String id;
  final String name;
  final int? durationDays;
  final num priceNpr;
  final List<String> features;
  final int? durationMonths;

  bool get goalBased => durationDays == null;

  String get durationLabel => goalBased
      ? 'Until you reach your goal'
      : durationMonths == null
      ? '$durationDays days'
      : '$durationMonths ${durationMonths == 1 ? 'month' : 'months'}';

  factory PackageOption.fromJson(Map<String, dynamic> json) {
    final months = json['duration_months'] as int?;
    final goalBased = json.containsKey('duration_months') && months == null;
    final days = json['duration_days'] as int?;
    final item = PackageOption(
      id: json['id'] as String,
      name: json['name'] as String,
      durationDays: goalBased
          ? null
          : days ?? (months == null ? 0 : months * 30),
      durationMonths: months,
      priceNpr: (json['price_npr'] ?? json['price']) as num,
      features: json['features'] == null
          ? (json['feature_description'] as String)
                .split('\n')
                .map((line) => line.trim())
                .where((line) => line.isNotEmpty)
                .toList()
          : List<String>.unmodifiable(json['features'] as List),
    );
    if (item.id.isEmpty ||
        item.name.isEmpty ||
        (goalBased ? days != null : item.durationDays! < 1) ||
        !item.priceNpr.isFinite ||
        item.priceNpr <= 0 ||
        item.features.isEmpty) {
      throw const FormatException('Invalid package record.');
    }
    return item;
  }
}

enum MembershipStatus { pending, active, scheduled, expired }

class PackageMembership {
  const PackageMembership({
    required this.id,
    required this.package,
    required this.status,
    required this.daysRemaining,
    this.startAt,
    this.endAt,
    this.clientId = '',
  });
  final String id;
  final PackageOption package;
  final MembershipStatus status;
  final int? daysRemaining;
  final DateTime? startAt;
  final DateTime? endAt;
  final String clientId;

  bool get isOpenGoal =>
      package.goalBased &&
      endAt == null &&
      (status == MembershipStatus.active ||
          status == MembershipStatus.scheduled);

  factory PackageMembership.fromJson(Map<String, dynamic> json) {
    final status = MembershipStatus.values.byName(json['status'] as String);
    final package = PackageOption.fromJson(
      Map<String, dynamic>.from(json['package'] as Map),
    );
    final start = json['start_at'] == null
        ? null
        : DateTime.parse(json['start_at'] as String);
    final end = json['end_at'] == null
        ? null
        : DateTime.parse(json['end_at'] as String);
    final remaining = json['days_remaining'] as int?;
    final openGoal =
        package.goalBased &&
        end == null &&
        (status == MembershipStatus.active ||
            status == MembershipStatus.scheduled);
    if ((remaining == null ? !openGoal : remaining < 0) ||
        (status != MembershipStatus.pending &&
            (start == null ||
                (!openGoal &&
                    (end == null ||
                        end.isBefore(start) ||
                        (!package.goalBased && end == start)))))) {
      throw const FormatException('Invalid membership dates.');
    }
    return PackageMembership(
      id: json['id'] as String,
      package: package,
      status: status,
      daysRemaining: remaining,
      startAt: start,
      endAt: end,
      clientId: json['client_id'] as String? ?? '',
    );
  }
}
