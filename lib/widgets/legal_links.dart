import 'package:flutter/material.dart';

import '../view/routes/app_routes.dart';
import '../view/routes/public_navigation.dart';

class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key});

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 8,
    children: [
      TextButton(
        key: const Key('terms_link'),
        onPressed: () => context.pushPublic(AppRoutes.termsPath),
        child: const Text('Terms and Conditions'),
      ),
      TextButton(
        key: const Key('login_privacy_policy_button'),
        onPressed: () => context.pushPublic(AppRoutes.privacyPolicyPath),
        child: const Text('Privacy Policy'),
      ),
    ],
  );
}
