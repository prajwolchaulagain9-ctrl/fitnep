import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/nutrition/plan_template.dart';
import '../../repo/nutrition/plan_template_repository.dart';

/// The shared template library, all templates or only the dietitian's own.
/// Released when the screen closes; screens invalidate it after changes.
final planTemplatesProvider = FutureProvider.autoDispose
    .family<PlanTemplateList, bool>(
      (ref, mineOnly) =>
          ref.watch(planTemplateRepositoryProvider).list(mineOnly: mineOnly),
    );

/// One template with its day-by-day content.
final planTemplateProvider = FutureProvider.autoDispose
    .family<PlanTemplate, String>(
      (ref, id) => ref.watch(planTemplateRepositoryProvider).get(id),
    );
