import 'package:flutter/material.dart';

import '../widgets/plan_comments_section.dart';
import '../../shared/top_back_button.dart';

class PlanCommentsPage extends StatelessWidget {
  const PlanCommentsPage({required this.planId, super.key});

  final String planId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Plan discussion'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [PlanCommentsSection(planId: planId)],
            ),
          ),
        ),
      ),
    );
  }
}
