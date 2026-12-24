import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/repo/admin/staff_account_repository.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/shared/friendly_error.dart';
import 'package:fitnep/repo/shared/token_storage.dart';
import 'package:fitnep/view/shared/connection_banner.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:fitnep/widgets/app_startup_view.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Auth extends Fake implements FirebaseAuth {
  @override
  User? get currentUser => null;
}

/// Fails every request with [failure] (a status code, or null for a
/// connection error) and counts attempts.
class _FailingAdapter implements HttpClientAdapter {
  _FailingAdapter({this.status, this.succeedOnAttempt});
  final int? status;
  final int? succeedOnAttempt;
  final methods = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    methods.add(options.method);
    if (succeedOnAttempt == methods.length) {
      return ResponseBody.fromString('', 204);
    }
    if (status != null) return ResponseBody.fromString('{}', status!);
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
    );
  }

  @override
  void close({bool force = false}) {}
}

DioException _dio({int? status, DioExceptionType? type, Object? cause}) {
  final options = RequestOptions(path: 'x');
  return DioException(
    requestOptions: options,
    type: type ?? DioExceptionType.unknown,
    error: cause,
    response: status == null
        ? null
        : Response<void>(requestOptions: options, statusCode: status),
  );
}

void main() {
  group('friendly error messages', () {
    test("Given an app failure, when its message shows, then it keeps its own wording", () {
      expect(
        friendlyErrorMessage(const AuthorizationFailure('Plan not found.')),
        'Plan not found.',
      );
      expect(
        friendlyErrorMessage(const StaffAccountFailure('Email already used.')),
        'Email already used.',
      );
      expect(
        friendlyErrorMessage(StateError('Sign in to continue.')),
        'Sign in to continue.',
      );
    });

    test("Given technical error text, when an error shows, then technical text is never shown", () {
      const generic = 'FitNep could not load clients. Please try again.';
      for (final error in <Object>[
        Exception('Client not found: 42'),
        const FormatException('Purchase id is invalid.'),
        ArgumentError('bad'),
        _Opaque(),
        '',
      ]) {
        final message = friendlyErrorMessage(error, action: 'load clients');
        expect(message, generic, reason: '$error');
      }
    });

    test("Given a transport error, when its message shows, then it explains the connection problem", () {
      expect(
        friendlyErrorMessage(
          _dio(type: DioExceptionType.connectionError),
          action: 'load your plan',
        ),
        contains('could not be reached while trying to load your plan'),
      );
      expect(
        friendlyErrorMessage(
          _dio(type: DioExceptionType.receiveTimeout),
          action: 'load your plan',
        ),
        contains('took too long'),
      );
      expect(
        friendlyErrorMessage(_dio(status: 503)),
        contains('temporarily unavailable'),
      );
      expect(friendlyErrorMessage(_dio(status: 401)), contains('sign in'));
      expect(friendlyErrorMessage(_dio(status: 403)), contains('access'));
      expect(friendlyErrorMessage(_dio(status: 404)), contains('not be found'));
      expect(
        friendlyErrorMessage(
          _dio(cause: StateError('The signed-in account changed.')),
        ),
        'The signed-in account changed.',
      );
      expect(
        friendlyErrorMessage(
          FirebaseAuthException(code: 'network-request-failed'),
          action: 'sign in',
        ),
        contains('Check your connection'),
      );
      expect(
        friendlyErrorMessage(TimeoutException('x'), action: 'sign in'),
        contains('took too long'),
      );
      for (final text in [
        friendlyErrorMessage(_dio(type: DioExceptionType.connectionError)),
        friendlyErrorMessage(_dio(status: 500)),
      ]) {
        expect(text, isNot(contains('DioException')));
      }
    });
  });

  group('automatic read retries', () {
    Future<_FailingAdapter> run(
      String method, {
      int? status,
      int? succeedOnAttempt,
    }) async {
      final adapter = _FailingAdapter(
        status: status,
        succeedOnAttempt: succeedOnAttempt,
      );
      final dio = Dio(BaseOptions(baseUrl: 'https://render.test/'))
        ..httpClientAdapter = adapter;
      final client = ApiClient(
        tokenStorage: TokenStorage(auth: _Auth()),
        dio: dio,
        resolveBackend: () async => 'https://render.test/',
      );
      addTearDown(() => dio.close(force: true));
      try {
        await client.dio.request<void>(
          'notifications',
          options: Options(method: method),
        );
      } on DioException {
        // Expected for requests that keep failing.
      }
      return adapter;
    }

    test("Given a read keeps failing, when it is retried, then it is retried at most twice and then fails", () async {
      final adapter = await run('GET');
      expect(adapter.methods, ['GET', 'GET', 'GET']);
    });

    test("Given a read recovers on the second retry, when it is retried, then it succeeds", () async {
      final adapter = await run('GET', succeedOnAttempt: 3);
      expect(adapter.methods, hasLength(3));
    });

    test("Given the server is unavailable, when a read runs, then it is retried too", () async {
      final adapter = await run('GET', status: 503);
      expect(adapter.methods, hasLength(3));
    });

    test("Given a write fails, when it runs, then it is never retried automatically", () async {
      for (final method in ['POST', 'PUT', 'PATCH', 'DELETE']) {
        final adapter = await run(method);
        expect(adapter.methods, [method], reason: method);
      }
    });

    test("Given the server rejects a request, when it runs, then it is not retried", () async {
      for (final status in [400, 403, 404, 409]) {
        final adapter = await run('GET', status: status);
        expect(adapter.methods, ['GET'], reason: '$status');
      }
    });

    test("Given repeated retries, when the worst-case wait is measured, then the wait is bounded", () {
      final total = readRetryDelays.fold(Duration.zero, (a, b) => a + b);
      expect(readRetryDelays, hasLength(2));
      expect(total, lessThan(const Duration(seconds: 3)));
    });
  });

  group('connection status', () {
    Future<List<String>> outcomes(
      HttpClientAdapter adapter,
      List<(String, int?)> requests,
    ) async {
      final events = <String>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://render.test/'))
        ..httpClientAdapter = adapter;
      final client = ApiClient(
        tokenStorage: TokenStorage(auth: _Auth()),
        dio: dio,
        resolveBackend: () async => 'https://render.test/',
      );
      client.dio.interceptors.add(
        ConnectionStatusInterceptor(
          onSuccess: () => events.add('ok'),
          onFailure: () => events.add('failed'),
        ),
      );
      addTearDown(() => dio.close(force: true));
      for (final (method, _) in requests) {
        try {
          await client.dio.request<void>(
            'notifications',
            options: Options(method: method),
          );
        } on DioException {
          // Reported through the interceptor.
        }
      }
      return events;
    }

    test("Given a read keeps failing, when retries finish, then the failure is reported once", () async {
      final adapter = _FailingAdapter();
      expect(await outcomes(adapter, [('GET', null)]), ['failed']);
      expect(adapter.methods, hasLength(3));
    });

    test("Given a read recovers, when retries finish, then it is reported only as a success", () async {
      final adapter = _FailingAdapter(succeedOnAttempt: 3);
      expect(await outcomes(adapter, [('GET', null)]), ['ok']);
    });

    test("Given server answers and gateway errors, when reachability is checked, then server answers count as reachable and gateway errors do not", () async {
      expect(await outcomes(_FailingAdapter(status: 409), [('GET', null)]), [
        'ok',
      ]);
      expect(await outcomes(_FailingAdapter(status: 504), [('GET', null)]), [
        'failed',
      ]);
      expect(await outcomes(_FailingAdapter(), [('POST', null)]), ['failed']);
    });

    test("Given requests stopped before sending, when reporting runs, then they are not reported", () async {
      final events = <String>[];
      final interceptor = ConnectionStatusInterceptor(
        onSuccess: () => events.add('ok'),
        onFailure: () => events.add('failed'),
      );
      final dio = Dio()
        ..httpClientAdapter = _FailingAdapter()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => handler.reject(
              DioException(
                requestOptions: options,
                error: StateError('The signed-in account changed.'),
              ),
              true,
            ),
          ),
        )
        ..interceptors.add(interceptor);
      addTearDown(() => dio.close(force: true));
      await expectLater(
        dio.get<void>('https://render.test/notifications'),
        throwsA(isA<DioException>()),
      );
      expect(events, isEmpty);
    });

    test("Given a manual check, when it runs, then it is bounded and updates the status", () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(connectionStatusProvider.notifier);
      notifier.reportFailure();
      expect(
        container.read(connectionStatusProvider),
        ConnectionStatus.unreachable,
      );

      final never = Completer<bool>();
      expect(
        await notifier.check(
          timeout: const Duration(milliseconds: 50),
          probe: () => never.future,
        ),
        isFalse,
      );
      expect(
        container.read(connectionStatusProvider),
        ConnectionStatus.unreachable,
      );

      expect(await notifier.check(probe: () async => true), isTrue);
      expect(container.read(connectionStatusProvider), ConnectionStatus.online);
    });
  });

  testWidgets(
    "Given the connection is lost, when the connection banner shows, then it retries and clears",
    (tester) async {
      final messenger = GlobalKey<ScaffoldMessengerState>();
      var serverUp = false;
      var probes = 0;
      final container = ProviderContainer(
        overrides: [
          connectionProbeProvider.overrideWithValue(() async {
            probes++;
            return serverUp;
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(connectionStatusProvider, (previous, next) {
        showConnectionBanner(messenger.currentState, previous, next);
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            scaffoldMessengerKey: messenger,
            home: const Scaffold(body: Text('Home')),
          ),
        ),
      );
      final notifier = container.read(connectionStatusProvider.notifier);
      final banner = find.byKey(const Key('connection_banner'));
      final retry = find.byKey(const Key('connection_banner_retry'));
      final connectedAgain = find.textContaining('Connected to FitNep again');

      // A transport failure shows one banner; a second failure adds nothing.
      notifier.reportFailure();
      await tester.pumpAndSettle();
      expect(banner, findsOneWidget);
      expect(find.textContaining('can’t be reached'), findsOneWidget);
      notifier.reportFailure();
      await tester.pumpAndSettle();
      expect(banner, findsOneWidget);

      // Try again while the server is still down keeps the banner and does
      // not claim the connection is back.
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(probes, 1);
      expect(banner, findsOneWidget);
      expect(connectedAgain, findsNothing);
      expect(
        container.read(connectionStatusProvider),
        ConnectionStatus.unreachable,
      );

      // Try again once the server is back hides the banner and confirms it.
      serverUp = true;
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(probes, 2);
      expect(banner, findsNothing);
      expect(connectedAgain, findsOneWidget);
      expect(container.read(connectionStatusProvider), ConnectionStatus.online);

      // The confirmation is a normal snack bar that closes by itself.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(connectedAgain, findsNothing);

      // A request that succeeds on its own clears the banner silently.
      notifier.reportFailure();
      await tester.pumpAndSettle();
      expect(banner, findsOneWidget);
      notifier.reportSuccess();
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(connectedAgain, findsNothing);

      // Dismiss hides the banner without pretending the server is back.
      notifier.reportFailure();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('connection_banner_dismiss')));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(
        container.read(connectionStatusProvider),
        ConnectionStatus.unreachable,
      );
    },
  );

  testWidgets(
    "Given startup is slow, when eight seconds pass, then startup explains the slow server",
    (tester) async {
      await tester.pumpWidget(MaterialApp(home: const AppStartupView()));
      expect(find.byKey(const Key('startup_slow_hint')), findsNothing);
      await tester.pump(AppStartupView.slowStartAfter);
      expect(find.byKey(const Key('startup_slow_hint')), findsOneWidget);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given shared states in $mode at 320px and 2x text, when they show, then they fit the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var retries = 0;
        Future<void> show(Widget child) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: mode,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: Scaffold(body: child),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        }

        await show(
          FitErrorState(
            title: 'Notifications unavailable',
            message: friendlyErrorMessage(
              _dio(type: DioExceptionType.connectionError),
              action: 'load your notifications',
            ),
            onRetry: () => retries++,
          ),
        );
        // At 2x text the message pushes the button below the fold; the state
        // scrolls, so the button must be reachable and work once scrolled to.
        final retry = find.byKey(const Key('fit_error_retry'));
        expect(retry, findsOneWidget);
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        final button = tester.getRect(retry);
        expect(button.top, greaterThanOrEqualTo(0));
        expect(button.bottom, lessThanOrEqualTo(640));
        expect(button.width, lessThanOrEqualTo(320));
        await tester.tap(retry);
        await tester.pump();
        expect(retries, 1);
        expect(tester.takeException(), isNull);
        await show(
          const FitEmptyState(
            title: 'No notifications yet',
            message: 'Updates about your plan and consultations appear here.',
          ),
        );
        await show(const FitLoadingState(label: 'Loading your plan'));
      },
    );
  }
}

class _Opaque {}
