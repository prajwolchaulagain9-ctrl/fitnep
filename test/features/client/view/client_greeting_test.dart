import 'dart:async';
import 'dart:io';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/packages/package_purchase_entity.dart';
import 'package:fitnep/repo/authorization/client_profile_repository.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/repo/packages/package_purchase_repository.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/shared/role_home.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/account/own_profile_controller.dart'
    show greetingName;
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/viewmodel/packages/membership_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/empty_notifications.dart';
import '../../../support/fake_water_server.dart';
import '../../../support/weight_sources.dart';

const _key = Key('client_home_greeting');

/// The instant when clocks in Nepal (UTC+05:45) show [hour]:[minute].
DateTime _nepal(int hour, [int minute = 0, int second = 0]) => DateTime.utc(
  2026,
  12,
  27,
  hour,
  minute,
  second,
).subtract(const Duration(hours: 5, minutes: 45));

String _shown(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_key)).data!;

void main() {
  // The real font: the test font is much wider than the text people see.
  setUpAll(() async {
    final font = File('lib/view/assets/fonts/Inter-Variable.ttf');
    await (FontLoader(
      'Inter',
    )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
  });

  test('Given each hour in Nepal, when the greeting is chosen, then it matches that part of the day', () {
    for (var hour = 0; hour < 24; hour++) {
      expect(
        nepalGreeting(_nepal(hour, 30)),
        hour < 5 || hour >= 21
            ? 'Good night'
            : hour < 12
            ? 'Good morning'
            : hour < 17
            ? 'Good afternoon'
            : 'Good evening',
        reason: '$hour:30',
      );
    }
  });

  test('Given the exact boundary times, when one second passes, then the greeting changes', () {
    for (final (hour, before, after) in [
      (5, 'Good night', 'Good morning'),
      (12, 'Good morning', 'Good afternoon'),
      (17, 'Good afternoon', 'Good evening'),
      (21, 'Good evening', 'Good night'),
    ]) {
      expect(nepalGreeting(_nepal(hour - 1, 59, 59)), before);
      expect(nepalGreeting(_nepal(hour)), after);
    }
    // Midnight only changes the date.
    expect(nepalGreeting(_nepal(23, 59, 59)), 'Good night');
    expect(nepalGreeting(_nepal(24)), 'Good night');
  });

  test('Given a phone in another time zone, when the greeting is chosen, then Nepal time decides', () {
    // The same instant, 05:00 in Nepal on 27 December, written with the clocks
    // of London, New York and Tokyo.
    for (final written in [
      '2026-12-26T23:15:00Z',
      '2026-12-26T18:15:00-05:00',
      '2026-12-27T08:15:00+09:00',
    ]) {
      final instant = DateTime.parse(written);
      expect(nepalGreeting(instant), 'Good morning', reason: written);
      // As the phone's own local time, whatever zone it uses.
      expect(nepalGreeting(instant.toLocal()), 'Good morning');
      expect(
        nepalGreeting(instant.toLocal().subtract(const Duration(seconds: 1))),
        'Good night',
      );
    }
  });

  test('Given stored full names, when the greeting name is read, then it is the first name or nothing', () {
    expect(greetingName('Barsha Pariyar'), 'Barsha');
    expect(greetingName('Barsha'), 'Barsha');
    expect(greetingName('  Barsha \t Kumari  Pariyar '), 'Barsha');
    expect(greetingName('बर्षा परियार'), 'बर्षा');
    for (final name in [
      'Dt. Barsha P.',
      'Dt Barsha P.',
      'dr. Barsha',
      'Dr Barsha',
    ]) {
      expect(greetingName(name), 'Barsha', reason: name);
    }
    expect(greetingName('Drishti Rai'), 'Drishti');
    expect(greetingName('Dt.'), isNull);
    expect(greetingName(''), isNull);
    expect(greetingName(' \t\n '), isNull);
  });

  Widget app(
    DateTime Function() now, {
    String? name = 'Barsha',
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
  }) => MaterialApp(
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: mode,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: ListView(
        children: [RoleGreeting(name: name, greetingKey: _key, now: now)],
      ),
    ),
  );

  testWidgets(
    'Given an open Home, when the app is resumed later in the day, then the greeting is right again without a timer',
    (tester) async {
      var now = _nepal(11, 59);
      await tester.pumpWidget(app(() => now));
      expect(_shown(tester), '👋 Good morning, Barsha');
      now = _nepal(17);
      // A pending timer would fail this test when it ends.
      await tester.pump(const Duration(hours: 6));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(_shown(tester), '👋 Good evening, Barsha');
    },
  );

  testWidgets(
    'Given the greeting, when a screen reader reads it, then the wave is left out',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(app(() => _nepal(13)));
      expect(_shown(tester), '👋 Good afternoon, Barsha');
      expect(find.bySemanticsLabel('Good afternoon, Barsha'), findsOneWidget);
      await tester.pumpWidget(app(() => _nepal(13), name: null));
      expect(_shown(tester), '👋 Good afternoon');
      semantics.dispose();
    },
  );

  testWidgets(
    'Given another page on top of Home, when the client goes back, then the greeting uses the current time',
    (tester) async {
      var now = _nepal(16, 59);
      await tester.pumpWidget(app(() => now));
      expect(_shown(tester), '👋 Good afternoon, Barsha');
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      now = _nepal(21);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(_shown(tester), '👋 Good night, Barsha');
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'Given a 320 px phone in $mode, when the text is large or the name long, then the greeting fits and stays compact',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(app(() => _nepal(13), mode: mode));
        expect(
          tester.getSize(find.byType(RoleGreeting)).height,
          lessThan(60),
          reason: 'one line',
        );
        await tester.pumpWidget(
          app(
            () => _nepal(13),
            name: 'Venkatanarasimharajuvaripeta',
            mode: mode,
            textScale: 2,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byKey(_key)).right,
          lessThanOrEqualTo(320 - 16),
        );
      },
    );
  }

  testWidgets(
    'Given a profile that is loading, unnamed or unavailable, when Home shows, then the greeting has no name and no loose comma',
    (tester) async {
      final loading = Completer<ClientProfile>();
      Future<ClientProfile> Function() load = () => loading.future;
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          ownClientProfileProvider.overrideWith((ref, uid) => load()),
          clientOnboardingProgressProvider.overrideWith(
            (ref, uid) async => const ClientOnboardingProgress(
              status: ClientOnboardingStatus.completed,
            ),
          ),
          notificationControllerProvider.overrideWith(EmptyNotifications.new),
          packagePurchaseRepositoryProvider.overrideWithValue(_NoPurchase()),
          authorizationRepositoryProvider.overrideWithValue(FakeWaterServer()),
          weightRepositoryProvider.overrideWithValue(MemoryWeightRepository()),
          weightQueueStoreProvider.overrideWithValue(MemoryWeightQueueStore()),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const ClientHomePage(clientId: 'client-1'),
          ),
        ),
      );
      await tester.pump();
      final unnamed = matches(
        RegExp(r'^👋 Good (morning|afternoon|evening|night)$'),
      );
      final named = matches(
        RegExp(r'^👋 Good (morning|afternoon|evening|night), Barsha$'),
      );
      expect(_shown(tester), unnamed);

      loading.complete(_profile('  Barsha Pariyar '));
      await tester.pumpAndSettle();
      expect(_shown(tester), named);

      Future<void> reload(Future<ClientProfile> Function() next) async {
        load = next;
        container.invalidate(ownClientProfileProvider('client-1'));
        await tester.pumpAndSettle();
      }

      // The name is known, so a failed refresh does not remove it.
      await reload(() async => throw StateError('offline'));
      expect(_shown(tester), named);
      for (final name in ['', '   ']) {
        await reload(() async => _profile(name));
        expect(_shown(tester), unnamed);
      }
      await reload(() async => throw StateError('offline'));
      expect(_shown(tester), unnamed);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Given a profile whose first load fails, when Home shows, then it works without a name and shows the name once the profile loads',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Object? error = StateError('offline');
      final weights = MemoryWeightRepository([weightRecord('2026-12-15', 64)]);
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          ownClientProfileProvider.overrideWith((ref, uid) async {
            if (error case final error?) throw error;
            return _profile('Barsha Pariyar');
          }),
          accountSessionProvider.overrideWith(
            (ref) => Stream.value(_profile('  ').account),
          ),
          clientMeasurementHistoryProvider.overrideWith(
            (ref, uid) async => const <MeasurementEntry>[],
          ),
          clientOnboardingProgressProvider.overrideWith(
            (ref, uid) async => const ClientOnboardingProgress(
              status: ClientOnboardingStatus.completed,
              heightCm: 160,
            ),
          ),
          notificationControllerProvider.overrideWith(EmptyNotifications.new),
          packagePurchaseRepositoryProvider.overrideWithValue(_NoPurchase()),
          authorizationRepositoryProvider.overrideWithValue(FakeWaterServer()),
          weightRepositoryProvider.overrideWithValue(weights),
          weightQueueStoreProvider.overrideWithValue(MemoryWeightQueueStore()),
        ],
      );
      addTearDown(container.dispose);
      Future<void> show(Widget page) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(theme: AppTheme.light, home: page),
          ),
        );
        await tester.pumpAndSettle();
      }

      const home = ClientHomePage(clientId: 'client-1');
      const greetings = '👋 Good (morning|afternoon|evening|night)';
      Finder onWeightTile(String text) => find.descendant(
        of: find.byKey(const Key('client_home_weight_tile')),
        matching: find.text(text),
      );

      container.listen(accountSessionProvider, (_, _) {});
      await show(home);
      final profile = container.read(ownClientProfileProvider('client-1'));
      expect((profile.hasError, profile.hasValue), (true, false));
      final session = container.read(accountSessionProvider);
      expect(greetingName(session.requireValue!.fullName), isNull);
      expect(_shown(tester), matches(RegExp('^$greetings\$')));

      // The rest of Home still shows and refreshes its own data.
      expect(onWeightTile('64 kg'), findsOneWidget);
      expect(find.text('Quick access'), findsOneWidget);
      await weights.addWeightRecord(weightRecord('2026-12-16', 63));
      await tester.fling(find.byKey(_key), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(onWeightTile('63 kg'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Leaving Home and opening it again loads the profile again.
      error = null;
      await show(const Scaffold());
      await show(home);
      expect(_shown(tester), matches(RegExp('^$greetings, Barsha\$')));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _NoPurchase extends Fake implements PackagePurchaseRepository {
  @override
  Future<PackagePurchaseEntity?> getCurrentPurchase() async => null;
}

ClientProfile _profile(String fullName) => ClientProfile(
  account: FitNepAccount(
    id: 'client-1',
    fullName: fullName,
    email: 'client@example.test',
    role: FitNepRole.client,
    isActive: true,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  ),
  fields: (
    fullName: fullName,
    birthDate: '',
    contactEmail: '',
    phone: '',
    gender: '',
  ),
  guardianConfirmed: false,
);
