import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/admin/package_entity.dart';
import '../../../viewmodel/admin/package_management_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/package_form.dart';

class EditPackagePage extends ConsumerStatefulWidget {
  /// The package to edit, passed as route extra.
  final PackageEntity package;

  const EditPackagePage({super.key, required this.package});

  @override
  ConsumerState<EditPackagePage> createState() => _EditPackagePageState();
}

class _EditPackagePageState extends ConsumerState<EditPackagePage> {
  Future<void> _update(PackageFormValues values) async {
    final updated = await ref
        .read(packageManagementControllerProvider.notifier)
        .updatePackage(
          id: widget.package.id,
          name: values.name,
          durationMonths: values.durationMonths,
          price: values.price,
          featureDescription: values.featureDescription,
        );
    if (mounted) context.pop(updated);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const FitAppBar(title: 'Edit package'),
    body: PackageForm(
      keyPrefix: 'edit_package',
      submitKey: const Key('edit_package_submit'),
      submitLabel: 'Save changes',
      savingLabel: 'Saving changes...',
      errorAction: 'save the package',
      package: widget.package,
      onSave: _update,
    ),
  );
}
