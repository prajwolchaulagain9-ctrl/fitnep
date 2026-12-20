import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/admin/staff_account_entity.dart';
import '../../../repo/admin/staff_account_repository.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/formats.dart';
import '../widgets/staff_records_list.dart';

class StaffAccountHistoryPage extends ConsumerWidget {
  const StaffAccountHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adminUid = ref.watch(routeSessionProvider).requireValue!.uid;
    final repository = ref.watch(staffAccountRepositoryProvider(adminUid));
    return Scaffold(
      appBar: const FitAppBar(title: 'Staff account history'),
      body: StaffRecordsList<StaffAccountHistoryEntry>(
        load: repository.history,
        emptyMessage: 'No staff account changes have been recorded.',
        emptyIcon: Icons.history_rounded,
        buildItem: (entry) => _HistoryCard(entry: entry),
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.entry});

  final StaffAccountHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final after = entry.after;
    final before = entry.before;
    return FitCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        title: Text(entry.action.label),
        subtitle: Text(
          '${after.displayName}\nBy ${entry.actor} • '
          '${formatDateTime(entry.completedAt.toLocal())}',
        ),
        leading: const IconBadge(icon: Icons.history_rounded),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (before == null || before.name != after.name)
            _AuditField('Name', before?.name, after.name),
          if (before == null || before.email != after.email)
            _AuditField('Email', before?.email, after.email),
          if (before == null || before.role != after.role)
            _AuditField('Role', before?.role.label, after.role.label),
          if (before == null || before.isActive != after.isActive)
            _AuditField(
              'Status',
              before == null ? null : _status(before),
              _status(after),
            ),
          _AuditField('Account ID', null, after.uid),
        ],
      ),
    );
  }
}

String _status(StaffAccount account) =>
    account.isActive ? 'Active' : 'Inactive';

class _AuditField extends StatelessWidget {
  const _AuditField(this.label, this.before, this.after);

  final String label;
  final String? before;
  final String? after;

  @override
  Widget build(BuildContext context) {
    final value = after ?? 'None';
    return FitDetailRow(
      label: label,
      value: before == null ? value : '$before → $value',
    );
  }
}
