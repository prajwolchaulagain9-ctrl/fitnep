import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/admin/package_management_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/package_form.dart';

class CreatePackagePage extends ConsumerStatefulWidget {
  const CreatePackagePage({super.key});

  @override
  ConsumerState<CreatePackagePage> createState() => _CreatePackagePageState();
}

class _CreatePackagePageState extends ConsumerState<CreatePackagePage> {
  /// One ID for the whole page, so a repeated save cannot create the package
  /// twice.
  late final String _requestId = _newRequestId();

  Future<void> _create(PackageFormValues values) async {
    final package = await ref
        .read(packageManagementControllerProvider.notifier)
        .createPackage(
          requestId: _requestId,
          name: values.name,
          durationMonths: values.durationMonths,
          price: values.price,
          featureDescription: values.featureDescription,
        );
    if (mounted) context.pop(package.name);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const FitAppBar(title: 'Create package'),
    body: PackageForm(
      keyPrefix: 'package',
      submitKey: const Key('create_package_submit'),
      submitLabel: 'Create package',
      savingLabel: 'Saving package...',
      errorAction: 'create the package',
      onSave: _create,
    ),
  );

  String _newRequestId() {
    final random = Random.secure().nextInt(0x7fffffff).toRadixString(36);
    return 'pkg_${DateTime.now().microsecondsSinceEpoch}_$random';
  }
}
