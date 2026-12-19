import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

/// Wellness Essentials has no approved product information yet, so the page
/// explains that it is coming. It lists no products and offers no buying.
class ClientWellnessEssentialsPage extends StatelessWidget {
  const ClientWellnessEssentialsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Wellness Essentials'),
        actions: const [TopBackButton()],
      ),
      body: const SafeArea(
        top: false,
        child: FitEmptyState(
          key: Key('wellness_essentials_coming_soon'),
          icon: Icons.spa_outlined,
          title: 'Wellness Essentials is coming soon',
          message:
              'FitNep is preparing information about its wellness products. '
              'When it is ready, you will find it here.',
        ),
      ),
    );
  }
}
