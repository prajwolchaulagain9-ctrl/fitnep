import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../repo/packages/package_repository.dart';
import '../../../model/packages/package_models.dart';
import '../../shared/formats.dart';
import '../widgets/package_card_header.dart';
import '../widgets/payment_widgets.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class PackagesPage extends ConsumerWidget {
  const PackagesPage({super.key, this.showDoItLater = false});

  final bool showDoItLater;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(packageAccountProvider)
      .when(
        skipLoadingOnRefresh: false,
        data: (user) => user == null
            ? const _PackagesFrame(
                child: FitEmptyState(
                  icon: Icons.lock_outline_rounded,
                  title: 'Sign in to continue',
                  message:
                      'Sign in to view available packages and your membership.',
                ),
              )
            : _PackageContent(
                key: ValueKey(user.uid),
                clientId: user.uid,
                showDoItLater: showDoItLater,
              ),
        loading: () => const _PackagesFrame(child: FitLoadingState()),
        error: (error, stack) => _PackagesFrame(
          child: FitErrorState(
            title: 'Packages unavailable',
            message: packageErrorMessage(
              error,
              'We couldn’t load your packages.',
            ),
            onRetry: () => ref.invalidate(packageAccountProvider),
          ),
        ),
      );
}

class _PackagesFrame extends StatelessWidget {
  const _PackagesFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const FitAppBar(title: 'Packages'),
    body: FitPageBody(child: child),
  );
}

class _PackageContent extends ConsumerStatefulWidget {
  const _PackageContent({
    super.key,
    required this.clientId,
    required this.showDoItLater,
  });

  final String clientId;
  final bool showDoItLater;
  @override
  ConsumerState<_PackageContent> createState() => _PackageContentState();
}

class _PackageContentState extends ConsumerState<_PackageContent> {
  String? _busyId;
  String? _requestPackageId;
  String? _requestId;
  String? _error;

  Future<void> _select(PackageOption item, {required bool isUpgrade}) async {
    if (_busyId != null) return;
    setState(() => _busyId = item.id);
    final confirmed = await confirmAction(
      context,
      title: 'Choose ${item.name}?',
      message:
          '${formatMoney(item.priceNpr)} for ${item.durationLabel}. '
          '${isUpgrade ? 'You’re selecting a new package at its full price. Once verified, it starts after your current paid packages end.' : 'Your package stays pending until your payment proof is verified.'}',
      confirmLabel: 'Confirm selection',
    );
    if (!mounted) return;
    if (!confirmed ||
        ref.read(packageAccountProvider).asData?.value?.uid !=
            widget.clientId) {
      setState(() => _busyId = null);
      return;
    }
    if (_requestPackageId != item.id) {
      _requestPackageId = item.id;
      _requestId = newPackageRequestId();
    }
    setState(() => _error = null);
    try {
      final membership = await ref
          .read(packageRepositoryProvider)
          .select(item.id, _requestId!, clientId: widget.clientId);
      if (!mounted) return;
      _requestId = null;
      _requestPackageId = null;
      ref.invalidate(packageMembershipsProvider);
      ref.invalidate(paymentCheckoutProvider);
      context.pushNamed(
        AppRoutes.clientCheckoutName,
        pathParameters: {'membershipId': membership.id},
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = packageErrorMessage(
          error,
          'We couldn’t save your selection. Please try again.',
        ),
      );
      ref.invalidate(availablePackagesProvider);
      ref.invalidate(packageMembershipsProvider);
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final catalog = ref.watch(availablePackagesProvider);
    final memberships = ref.watch(packageMembershipsProvider);
    final records = memberships.value ?? const <PackageMembership>[];
    final hasPending = records.any(
      (item) => item.status == MembershipStatus.pending,
    );
    final pendingGoal = records.any(
      (item) =>
          item.status == MembershipStatus.pending && item.package.goalBased,
    );
    final hasPaid = records.any(
      (item) =>
          item.status == MembershipStatus.active ||
          item.status == MembershipStatus.scheduled,
    );
    final openGoal = records.any((member) => member.isOpenGoal);
    final note = pendingGoal
        ? 'Finish checkout for your goal-based program. You can choose another plan after completing it.'
        : hasPending
        ? 'Finish checkout and wait for verification before choosing another package.'
        : openGoal
        ? 'You can choose another plan once your goal-based program is complete.'
        : hasPaid
        ? 'A new package costs its full listed price. Once verified, it starts after your current paid packages end.'
        : null;
    return Scaffold(
      appBar: FitAppBar(
        title: 'Packages',
        actions: [
          IconButton(
            tooltip: 'Refresh packages and membership',
            onPressed: _busyId == null
                ? () {
                    ref.invalidate(availablePackagesProvider);
                    ref.invalidate(packageMembershipsProvider);
                    ref.invalidate(paymentCheckoutProvider);
                  }
                : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FitPageScroll(
        children: [
          if (widget.showDoItLater) ...[
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: _busyId == null
                    ? () => context.goNamed(AppRoutes.clientHomeName)
                    : null,
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Do it later'),
              ),
            ),
            const SizedBox(height: 12),
          ],
          GradientHeader(
            key: const Key('packages_intro'),
            padding: AppLayout.cardPadding,
            child: Row(
              children: [
                const IconBadge(icon: Icons.workspace_premium_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Prices are in NPR. After choosing a package, upload your '
                    'payment proof and our team verifies it before your '
                    'programme starts.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (hasPending || hasPaid) ...[
            const SectionHeader(title: 'Your membership'),
            const SizedBox(height: 12),
            for (final member in records.where(
              (member) => member.status != MembershipStatus.expired,
            ))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: MembershipCard(member: member),
              ),
          ],
          OutlinedButton.icon(
            onPressed: () => context.push(AppRoutes.clientMembership),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Membership and payment history'),
          ),
          if (memberships.isLoading) const FitLoadingState(),
          if (memberships.hasError) ...[
            const SizedBox(height: AppSpacing.md),
            FitInlineError(
              message: packageErrorMessage(
                memberships.error!,
                'We couldn’t load your membership.',
              ),
              onRetry: () => ref.invalidate(packageMembershipsProvider),
            ),
          ],
          const SizedBox(height: AppSpacing.section),
          SectionHeader(title: 'Available packages', subtitle: note),
          const SizedBox(height: AppSpacing.md),
          if (_error case final error?) ...[
            FitErrorText(error),
            const SizedBox(height: AppSpacing.md),
          ],
          catalog.when(
            loading: () => const FitLoadingState(),
            error: (error, stack) => FitInlineError(
              message: packageErrorMessage(
                error,
                'We couldn’t load available packages.',
              ),
              onRetry: () => ref.invalidate(availablePackagesProvider),
            ),
            data: (items) => items.isEmpty
                ? const FitEmptyState(
                    icon: Icons.inventory_2_outlined,
                    title: 'No packages yet',
                    message: 'No packages are available right now. Please check back soon.',
                  )
                : Column(
                    children: [
                      for (final item in items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: FitCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                PackageCardHeader(packageName: item.name),
                                const SizedBox(height: 12),
                                Text(
                                  formatMoney(item.priceNpr),
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(
                                        color: theme.colorScheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                                const SizedBox(height: 6),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: StatusChip(
                                    icon: Icons.schedule_rounded,
                                    tone: FitTone.info,
                                    label: item.goalBased
                                        ? item.durationLabel
                                        : '${item.durationLabel} of support',
                                  ),
                                ),
                                const SizedBox(height: 16),
                                for (final feature in item.features)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          Icons.check_circle_outline_rounded,
                                          size: AppSizes.iconSmall,
                                          color: theme.colorScheme.primary,
                                        ),
                                        const SizedBox(width: AppSpacing.sm),
                                        Expanded(child: Text(feature)),
                                      ],
                                    ),
                                  ),
                                const SizedBox(height: 12),
                                FilledButton(
                                  key: Key('select_package_${item.id}'),
                                  onPressed:
                                      _busyId != null ||
                                          hasPending ||
                                          openGoal ||
                                          memberships.isLoading ||
                                          !memberships.hasValue ||
                                          memberships.hasError
                                      ? null
                                      : () => _select(item, isUpgrade: hasPaid),
                                  child: Text(
                                    _busyId == item.id
                                        ? 'Selecting…'
                                        : hasPending
                                        ? 'Awaiting payment verification'
                                        : 'Choose ${item.name}',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
