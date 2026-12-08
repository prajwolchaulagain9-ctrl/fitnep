import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../viewmodel/shared/connection_status.dart';
import '../../widgets/ui/fitnep_ui.dart';

/// Shows a single "can't reach FitNEP" banner while the server is
/// unreachable and hides it once a request succeeds again.
void showConnectionBanner(
  ScaffoldMessengerState? messenger,
  ConnectionStatus? previous,
  ConnectionStatus next,
) {
  if (messenger == null) return;
  if (next == ConnectionStatus.online) {
    messenger.hideCurrentMaterialBanner();
    if (previous == ConnectionStatus.checking) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Connected to FitNEP again. Tap Try again on the screen to reload.',
            ),
          ),
        );
    }
    return;
  }
  if (previous == ConnectionStatus.online) {
    messenger
      ..hideCurrentMaterialBanner()
      ..showMaterialBanner(
        const MaterialBanner(
          key: Key('connection_banner'),
          content: ConnectionBannerMessage(),
          leading: _BannerIcon(),
          actions: [_RetryButton(), _DismissButton()],
        ),
      );
  }
}

class ConnectionBannerMessage extends ConsumerWidget {
  const ConnectionBannerMessage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checking =
        ref.watch(connectionStatusProvider) == ConnectionStatus.checking;
    return Semantics(
      liveRegion: true,
      child: Text(
        checking
            ? 'Checking the connection to FitNEP…'
            : 'FitNEP can’t be reached right now. Check your connection, '
                  'then try again. The server may take up to a minute to wake up.',
      ),
    );
  }
}

class _BannerIcon extends StatelessWidget {
  const _BannerIcon();

  @override
  Widget build(BuildContext context) =>
      const IconBadge(icon: Icons.cloud_off_rounded, tone: FitTone.warning);
}

class _RetryButton extends ConsumerWidget {
  const _RetryButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checking =
        ref.watch(connectionStatusProvider) == ConnectionStatus.checking;
    return TextButton(
      key: const Key('connection_banner_retry'),
      onPressed: checking
          ? null
          : () => ref.read(connectionStatusProvider.notifier).check(),
      child: Text(checking ? 'Checking…' : 'Try again'),
    );
  }
}

class _DismissButton extends StatelessWidget {
  const _DismissButton();

  @override
  Widget build(BuildContext context) => TextButton(
    key: const Key('connection_banner_dismiss'),
    onPressed: () => ScaffoldMessenger.of(context).hideCurrentMaterialBanner(),
    child: const Text('Dismiss'),
  );
}
