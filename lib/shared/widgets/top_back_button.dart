import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';

/// The back control of a deeper page, at the top right of its app bar next
/// to the page's other actions.
///
/// It appears exactly where Flutter's app bar would have shown its automatic
/// back button: only when the current route has a page below it (or handles
/// a pop itself). Main dashboard tabs are opened with `context.go`, which
/// replaces the history, so they never show it; pages pushed from a tab or
/// from another page do. Tapping it calls [Navigator.maybePop], which returns
/// to the real previous screen (go_router pushes and imperative routes
/// alike) and respects each page's [PopScope] (for example while a draft is
/// saving). Full-screen dialogs show a close button instead.
class TopBackButton extends StatelessWidget {
  const TopBackButton({super.key});

  static const buttonKey = Key('top_back_button');

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route == null || !route.impliesAppBarDismissal) {
      return const SizedBox.shrink();
    }
    final close = route is PageRoute && route.fullscreenDialog;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 4),
      child: close
          ? const CloseButton(key: buttonKey)
          : const BackButton(key: buttonKey),
    );
  }
}

/// The same back arrow for a public page without an app bar (sign-in,
/// About, Our dietitians). The page places it at the top right. Opened from a
/// link, such a page has no previous screen, so it leads to Welcome instead.
class PublicPageBackButton extends StatelessWidget {
  const PublicPageBackButton({super.key});

  @override
  Widget build(BuildContext context) => BackButton(
    key: TopBackButton.buttonKey,
    onPressed: () {
      if (context.canPop()) {
        context.pop();
      } else {
        context.goNamed(AppRoutes.welcome);
      }
    },
  );
}
