import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

/// Explore: success stories, results and feedback that FitNep clients chose
/// to share. Stories need staff review, the client's confirmation and
/// separate consent for each photo and detail (owner decision D7), and none
/// exist yet, so the page shows only an empty state. It never shows sample
/// or invented stories.
class ClientExplorePage extends StatelessWidget {
  const ClientExplorePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Explore'),
        actions: const [TopBackButton()],
      ),
      body: const SafeArea(
        top: false,
        child: FitEmptyState(
          key: Key('explore_stories_empty'),
          icon: Icons.auto_awesome_outlined,
          title: 'No success stories yet',
          message:
              'Success stories from FitNep clients will appear here once '
              'clients choose to share them.',
        ),
      ),
    );
  }
}
