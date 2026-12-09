import '../../model/packages/payment_models.dart';

/// What the admin dashboard shows about the payment review queue. It is
/// built from the complete pending list (`GET /admin/payments?status=pending`
/// is not paged), so the count is never a partial figure.
class AdminPaymentSummary {
  const AdminPaymentSummary({
    required this.pendingCount,
    required this.latest,
    this.oldestWaitingSince,
  });

  final int pendingCount;

  /// The newest pending payments, newest first (at most [latestLimit]).
  final List<PackagePayment> latest;

  /// When the longest-waiting pending payment was submitted.
  final DateTime? oldestWaitingSince;

  static const latestLimit = 5;
}

AdminPaymentSummary summarizePendingPayments(List<PackagePayment> payments) {
  final pending =
      payments
          .where((payment) => payment.status == PaymentStatus.pending)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return AdminPaymentSummary(
    pendingCount: pending.length,
    latest: pending.take(AdminPaymentSummary.latestLimit).toList(),
    oldestWaitingSince: pending.isEmpty ? null : pending.last.createdAt,
  );
}

/// The first word of a display name, for the dashboard greeting.
String? greetingName(String fullName) {
  final words = fullName.trim().split(RegExp(r'\s+'));
  return words.first.isEmpty ? null : words.first;
}
