import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../routes/app_router.dart';
import '../../routes/app_routes.dart';
import '../../../viewmodel/authorization/authorization_refresh.dart';
import '../../../repo/shared/firebase_providers.dart';
import '../../../repo/authentication/hosted_session_service.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../viewmodel/notifications/notification_destination_controller.dart';
import '../../../repo/authentication/password_recovery_service.dart';

// US 2 session revocation. Firebase remains the shared authentication state.
class PasswordResetSessionObserver extends ConsumerStatefulWidget {
  const PasswordResetSessionObserver({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<PasswordResetSessionObserver> createState() =>
      _PasswordResetSessionObserverState();
}

class _PasswordResetSessionObserverState
    extends ConsumerState<PasswordResetSessionObserver>
    with WidgetsBindingObserver {
  PasswordRecoveryService? _recovery;
  StreamSubscription<User?>? _subscription;
  Timer? _timer;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // Firebase may still be initializing (firebaseInitializationProvider is
    // resolving). Wait for it before reading Firebase providers, or the
    // cached provider error would break every later Firebase read.
    WidgetsBinding.instance.addObserver(this);
    _waitForFirebase();
  }

  void _waitForFirebase() {
    unawaited(
      ref
          .read(firebaseInitializationProvider.future)
          .then((_) {
            if (!mounted) return;
            _tryInitRecovery();
            _startChecking();
          })
          .catchError((Object _) {}),
    );
  }

  void _tryInitRecovery() {
    if (_recovery != null) return;
    if (!ref.read(firebaseInitializationProvider).hasValue) return;
    try {
      _recovery = PasswordRecoveryService(
        ref.read(firebaseAuthProvider),
        beforeSignOut: ref.read(hostedSessionServiceProvider).end,
      );
      _subscription = _recovery!.auth.authStateChanges().listen((_) {
        ref.invalidate(notificationControllerProvider);
        ref.invalidate(notificationDestinationProvider);
        _startChecking();
      }, onError: (Object error) {});
    } on Exception {
      // Firebase isn't initialized yet. Retry on app resume.
    }
  }

  void _startChecking() {
    _timer?.cancel();
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        _recovery == null ||
        _recovery!.auth.currentUser == null ||
        (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    _timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_check()),
    );
    unawaited(_check());
  }

  Future<void> _check() async {
    if (_checking || !mounted || _recovery == null) return;
    _checking = true;
    try {
      final ended = await _recovery!.signOutIfSessionRevoked();
      if (mounted && !ended) {
        ref.read(authorizationRefreshProvider.notifier).refresh();
      }
      if (mounted && ended && _recovery!.auth.currentUser == null) {
        _timer?.cancel();
        final router = ref.read(appRouterProvider);
        final path = router.routeInformationProvider.value.uri.path;
        if (path != AppRoutes.forgotPasswordPath &&
            path != AppRoutes.resetPasswordPath) {
          router.goNamed(AppRoutes.login);
        }
      }
    } catch (_) {
    } finally {
      _checking = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_recovery == null) {
        if (ref.read(firebaseInitializationProvider).hasValue) {
          _tryInitRecovery();
        } else {
          _waitForFirebase();
        }
      }
      _startChecking();
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_subscription?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
