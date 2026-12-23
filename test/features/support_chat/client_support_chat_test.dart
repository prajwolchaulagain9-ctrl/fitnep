import 'dart:async';

import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/model/support_chat/support_chat_message.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/client/pages/client_support_chat_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/support_chat/support_chat_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/support_chat_server.dart';

const _input = Key('client_chat_input');
const _send = Key('client_chat_send');
const _emergency = Key('client_chat_emergency');
const _sharingOff = Key('client_chat_sharing_off');

FakeSupportChatServer _clientServer() => FakeSupportChatServer(
  senderId: 'asha',
  senderRole: 'client',
  senderName: 'Asha Sharma',
);

void main() {
  testWidgets("Given client support chat, when the client reads staff replies and sends a message, then the reply shows and the message sends", (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: (
          [
            chatText('m1', 'Is tea allowed?'),
            chatText(
              'm2',
              'Yes, without sugar.',
              sender: 'staff-1',
              role: 'staff',
              name: 'Hari',
            ),
          ],
          null,
        ),
      };
    await _open(tester, server);
    expect(find.textContaining('Hari · Staff ·'), findsOneWidget);
    expect(find.textContaining('You ·'), findsOneWidget);
    expect(find.textContaining('coming soon'), findsNothing);

    await tester.enterText(find.byKey(_input), ' Thank you ');
    await tester.pump();
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();
    expect(server.sent.single['text'], 'Thank you');
    expect(find.text('Thank you'), findsOneWidget);
    // The newest message is last, above the notice and the message box.
    double y(Finder finder) => tester.getTopLeft(finder).dy;
    expect(
      y(find.text('Is tea allowed?')),
      lessThan(y(find.text('Yes, without sugar.'))),
    );
    expect(
      y(find.text('Yes, without sugar.')),
      lessThan(y(find.text('Thank you'))),
    );
    expect(y(find.text('Thank you')), lessThan(y(find.byKey(_emergency))));
    expect(y(find.byKey(_emergency)), lessThan(y(find.byKey(_input))));
    // Only this client's own conversation is ever asked for.
    expect(server.requests.map((request) => request.path).toSet(), {
      'support-chat/asha',
      'support-chat/asha/messages',
    });
  });

  testWidgets("Given no published plan yet, when the chat opens, then the chat is locked", (
    tester,
  ) async {
    final server = _clientServer()..locked = true;
    await _open(tester, server);
    expect(find.byKey(const Key('client_chat_locked')), findsOneWidget);
    expect(find.text(SupportChatScreenText.lockedTitle), findsOneWidget);
    expect(find.text(SupportChatScreenText.lockedMessage), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(server.historyReads, 0);
  });

  testWidgets("Given sharing is off, when the client opens chat, then the client can read but not write", (
    tester,
  ) async {
    final server = _clientServer()
      ..canSend = false
      ..pages = {
        null: ([chatText('m1', 'Earlier message')], null),
      };
    await _open(tester, server);
    expect(find.text('Earlier message'), findsOneWidget);
    expect(find.byKey(_sharingOff), findsOneWidget);
    expect(find.text(SupportChatScreenText.sharingOff), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    // The emergency notice stays.
    expect(find.byKey(_emergency), findsOneWidget);

    // Turning it on in Privacy preferences opens the message box on return.
    await tester.tap(find.text(SupportChatScreenText.openPrivacyPreferences));
    await tester.pumpAndSettle();
    expect(find.text('privacy page'), findsOneWidget);
    server.canSend = true;
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byKey(_sharingOff), findsNothing);
    expect(find.byKey(_input), findsOneWidget);
  });

  testWidgets("Given sharing is turned off elsewhere, when the chat updates, then the history is kept", (tester) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatText('m1', 'Earlier message')], null),
      }
      ..sendStatus = 403
      ..sendCode = 'support-chat-sharing-required';
    await _open(tester, server);
    await tester.enterText(find.byKey(_input), 'Hello');
    await tester.pump();
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();
    expect(find.text('Earlier message'), findsOneWidget);
    expect(find.byKey(_sharingOff), findsOneWidget);
    expect(find.byKey(_input), findsNothing);
  });

  testWidgets("Given the emergency details, when they are not tapped, then they stay closed and open only when tapped", (tester) async {
    await _open(tester, _clientServer());
    expect(find.text(SupportChatScreenText.emergencyNotice), findsOneWidget);
    expect(find.text(SupportChatScreenText.emergencyTitle), findsNothing);
    await tester.tap(find.byKey(_emergency));
    await tester.pumpAndSettle();
    expect(find.text(SupportChatScreenText.emergencyTitle), findsOneWidget);
    expect(find.text(SupportChatScreenText.emergencyMessage), findsOneWidget);
    await tester.tap(find.text('I understand'));
    await tester.pumpAndSettle();
    expect(find.text(SupportChatScreenText.emergencyTitle), findsNothing);
  });

  testWidgets("Given a chat photo, when it is opened, then the client's own preview opens and photos are added on Meals", (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatPhoto('photo-1')], null),
      };
    await _open(tester, server);
    await tester.tap(find.text('View meal photo'));
    await tester.pumpAndSettle();
    expect(find.text('photo photo-1'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('client_chat_photo')));
    await tester.pumpAndSettle();
    expect(find.text('meals page'), findsOneWidget);
    server.pages = {
      null: ([chatPhoto('photo-1'), chatPhoto('photo-2')], null),
    };
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('View meal photo'), findsNWidgets(2));
  });

  testWidgets("Given a chat message, when its length is counted, then it is counted as the server counts it", (tester) async {
    final server = _clientServer();
    await _open(tester, server);
    IconButton button() => tester.widget(find.byKey(_send));
    await tester.enterText(find.byKey(_input), 'a' * 2000);
    await tester.pump();
    expect(button().onPressed, isNotNull);
    await tester.enterText(find.byKey(_input), 'a' * 2001);
    await tester.pump();
    expect(button().onPressed, isNull);
    expect(find.textContaining('2,001 of 2,000'), findsOneWidget);
    // One family emoji looks like one character but is five code points.
    await tester.enterText(find.byKey(_input), '👨‍👩‍👧' * 500);
    await tester.pump();
    expect(button().onPressed, isNull);
    expect(server.sent, isEmpty);
    expect(supportChatMessageLength(' 👨‍👩‍👧 '), 5);
  });

  testWidgets("Given a refresh fails, when the client chat updates, then the client's own messages stay", (
    tester,
  ) async {
    final server = _clientServer()
      ..pages = {
        null: ([chatText('m1', 'My message')], null),
      };
    await _open(tester, server);
    server.historyStatus = 500;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('My message'), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final canSend in [true, false]) {
      testWidgets("Given client support chat in ${mode.name} with a keyboard (canSend $canSend), when it opens at 320 px and 2x text, then it fits the screen", (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        addTearDown(tester.view.reset);
        await _open(
          tester,
          _clientServer()
            ..canSend = canSend
            ..pages = {
              null: ([chatText('m1', 'A longer message ' * 8)], null),
            },
          mode: mode,
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        if (canSend) {
          await tester.enterText(find.byKey(_input), 'Line\n' * 6);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(_send).hitTestable(), findsOneWidget);
        }
      });
    }
  }

  group('requests that overlap', () {
    const target = (clientId: 'asha', viewerId: 'staff-1');
    Future<(ProviderContainer, SupportChatController)> start(
      FakeSupportChatServer server,
    ) async {
      final container = ProviderContainer(
        overrides: [
          supportChatRepositoryProvider.overrideWithValue(server.repository),
        ],
      );
      addTearDown(container.dispose);
      final provider = supportChatControllerProvider(target);
      container.listen(provider, (_, _) {});
      await container.read(provider.future);
      return (container, container.read(provider.notifier));
    }

    List<String> shown(ProviderContainer container) => [
      for (final message
          in container
              .read(supportChatControllerProvider(target))
              .requireValue
              .messages)
        message.id,
    ];

    test("Given a sent message, when a slow earlier refresh returns, then it never hides the sent message", () async {
      final server = FakeSupportChatServer();
      final (container, chat) = await start(server);
      final hold = server.holdNextHistory = Completer<void>();
      final slow = chat.refresh();
      await Future<void>.delayed(Duration.zero);
      await chat.send('Hello', requestId: 'request-0000000001');
      expect(shown(container), ['sent-request-0000000001']);
      hold.complete();
      await slow;
      expect(shown(container), ['sent-request-0000000001']);
    });

    test("Given an older chat page, when a refresh runs, then the older page is dropped and no gap is left", () async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatText('m3', '3')], 'c3'),
          'c3': ([chatText('m1', '1'), chatText('m2', '2')], null),
          'c5': ([chatText('m4', '4')], 'c4'),
          'c4': ([chatText('m3', '3')], 'c3'),
        };
      final (container, chat) = await start(server);
      final hold = server.holdNextHistory = Completer<void>();
      final older = chat.loadOlder();
      await Future<void>.delayed(Duration.zero);
      server.pages[null] = ([chatText('m5', '5')], 'c5');
      await chat.refresh();
      // A second "older" request is under way when the first one answers.
      final next = chat.loadOlder();
      hold.complete();
      await older;
      await next;
      expect(shown(container), ['m4', 'm5']);
      await chat.loadOlder();
      await chat.loadOlder();
      expect(shown(container), ['m1', 'm2', 'm3', 'm4', 'm5']);
    });

    test("Given a message already shown, when the chat refreshes, then the message is never added twice", () async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatText('m2', '2'), chatText('m3', '3')], 'c2'),
          'c2': ([chatText('m1', '1'), chatText('m2', '2')], null),
        };
      final (container, chat) = await start(server);
      await chat.loadOlder();
      expect(shown(container), ['m1', 'm2', 'm3']);
    });

    test("Given an older page fails, when the user asks for it again, then it can be requested again", () async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatText('m2', '2')], 'c2'),
          'c2': ([chatText('m1', '1')], null),
        };
      final (container, chat) = await start(server);
      server.historyStatus = 500;
      await chat.loadOlder();
      final failed = container
          .read(supportChatControllerProvider(target))
          .requireValue;
      expect(failed.olderError, isNotNull);
      expect(failed.loadingOlder, isFalse);
      server.historyStatus = 200;
      await chat.loadOlder();
      expect(shown(container), ['m1', 'm2']);
    });
  });
}

Future<void> _open(
  WidgetTester tester,
  FakeSupportChatServer server, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  GoRoute page(String path, String Function(GoRouterState) label) => GoRoute(
    path: path,
    builder: (_, state) => Scaffold(appBar: AppBar(), body: Text(label(state))),
  );
  final router = GoRouter(
    initialLocation: AppRoutes.clientSupportChat,
    routes: [
      GoRoute(
        path: AppRoutes.clientSupportChat,
        builder: (_, _) => const ClientSupportChatPage(clientId: 'asha'),
      ),
      page(AppRoutes.clientPrivacyPreferences, (_) => 'privacy page'),
      page(AppRoutes.clientMeals, (_) => 'meals page'),
      page(
        '${AppRoutes.clientMealPhotos}/:photoId',
        (state) => 'photo ${state.pathParameters['photoId']}',
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        supportChatRepositoryProvider.overrideWithValue(server.repository),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
