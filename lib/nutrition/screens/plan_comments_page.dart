import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../widgets/plan_comments_section.dart';

class PlanCommentsPage extends StatelessWidget {
  const PlanCommentsPage({required this.planId, super.key});

  final String planId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const FitAppBar(title: 'Plan discussion'),
    body: FitPageList(children: [PlanCommentsSection(planId: planId)]),
  );
}
