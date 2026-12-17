import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../repo/authentication/hosted_session_service.dart';
import '../../../repo/shared/firebase_providers.dart';
import '../../../viewmodel/authentication/hosted_session_ready.dart';
import '../../../viewmodel/client/offline_published_plan.dart';

class HostedSessionGate extends ConsumerStatefulWidget {
  const HostedSessionGate({
    super.key,
    required this.uid,
    required this.child,
    this.allowOfflineClientSession = false,
  });
  final String uid;
  final Widget child;
  final bool allowOfflineClientSession;

  @override
  ConsumerState<HostedSessionGate> createState() => _HostedSessionGateState();
}

class _HostedSessionGateState extends ConsumerState<HostedSessionGate> {
  String? _verifiedSession;

  @override
  void didUpdateWidget(HostedSessionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) _verifiedSession = null;
  }

  @override
  Widget build(BuildContext context) {
    final ready = hostedSessionReadyProvider(widget.uid);
    final state = ref.watch(ready);
    if (widget.allowOfflineClientSession) {
      final offline = offlineClientSessionProvider(widget.uid);
      // Keep the expiry check ready before a failed resume can unmount Meals.
      final saved = ref.watch(offline).asData?.value;
      ref.listen(ready, (_, next) {
        if (next.asData?.value != null) ref.invalidate(offline);
      });
      final transient = canShowSavedPlan(state.error);
      if (state.asData case final verified?) {
        _verifiedSession = verified.value;
      } else if (state.hasError && !transient) {
        _verifiedSession = null;
      }
      if (saved != null &&
          _verifiedSession == saved.id &&
          (transient || state.isLoading)) {
        return widget.child;
      }
    }
    return state.when(
      // Returning from a platform picker must keep the current form mounted
      // while the session is checked. A forced reload still shows loading.
      skipLoadingOnRefresh: true,
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'FitNep could not confirm your session. Check your connection and try again.',
                ),
                TextButton(
                  onPressed: () => ref.invalidate(ready),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (_) => widget.child,
    );
  }
}

// Polling and lifecycle resume only verify. Taps/keyboard input report activity.
class HostedSessionObserver extends ConsumerStatefulWidget {
  const HostedSessionObserver({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<HostedSessionObserver> createState() =>
      _HostedSessionObserverState();
}

class _HostedSessionObserverState extends ConsumerState<HostedSessionObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _activity() {
    // Activity reporting is optional. Never read Firebase-backed providers
    // before initialization completes, or their cached error breaks login and
    // other API flows for the rest of the session.
    if (!ref.read(firebaseInitializationProvider).hasValue) return;
    try {
      final service = ref.read(hostedSessionServiceProvider);
      // Visible requests/guards report errors. A gesture never exposes data itself.
      unawaited(service.humanActivity().catchError((Object _) {}));
    } catch (_) {
      // A tap before Firebase is ready must not poison or surface an error.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(hostedSessionReadyProvider);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _activity(),
    child: Focus(
      onKeyEvent: (_, _) {
        _activity();
        return KeyEventResult.ignored;
      },
      child: widget.child,
    ),
  );
}
