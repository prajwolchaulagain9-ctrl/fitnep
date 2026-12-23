import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/model/support_chat/support_chat_message.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/staff/pages/staff_chat_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/support_chat_server.dart';

const _input = Key('staff_chat_input');
const _send = Key('staff_chat_send');
const _sendError = Key('staff_chat_send_error');

void main() {
  testWidgets("Given staff chat replies, when the chat opens, then quick replies are grouped and the latest message shows", (
    tester,
  ) async {
    final server = FakeSupportChatServer()
      ..pages = {
        null: (
          [for (var i = 0; i < 30; i++) chatText('m$i', 'Reply $i')],
          null,
        ),
      };
    await _open(tester, server);
    expect(find.text('Reply 29'), findsOneWidget);
    expect(find.textContaining('Asha Sharma ·'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, 480));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Jump to latest message'));
    await tester.pumpAndSettle();
    expect(find.text('Reply 29'), findsOneWidget);
    expect(find.byTooltip('Jump to latest message'), findsNothing);
  });

  testWidgets("Given staff chat messages, when the chat shows, then server order, each sender, and older messages show", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final server = FakeSupportChatServer()
      ..pages = {
        null: (
          [
            chatText('m2', 'Is tea allowed?'),
            chatText(
              'm3',
              'Yes, without sugar.',
              sender: 'staff-2',
              role: 'staff',
              name: 'Mina',
            ),
            chatText('m4', 'Keep it up.', sender: 'staff-1', role: 'staff'),
            chatPhoto('photo-1'),
          ],
          'cursor-1',
        ),
        'cursor-1': ([chatText('m1', 'Hello')], null),
      };
    await _open(tester, server);
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(y('Is tea allowed?'), lessThan(y('Yes, without sugar.')));
    expect(y('Yes, without sugar.'), lessThan(y('Keep it up.')));
    expect(y('Keep it up.'), lessThan(y('View meal photo')));
    expect(find.textContaining('Asha Sharma ·'), findsNWidgets(2));
    expect(find.textContaining('Mina · Staff ·'), findsOneWidget);
    expect(find.textContaining('You ·'), findsOneWidget);

    await tester.tap(find.text('Load older messages'));
    await tester.pumpAndSettle();
    expect(y('Hello'), lessThan(y('Is tea allowed?')));
    expect(find.text('Load older messages'), findsNothing);
    expect(server.requests.map((request) => request.path).toSet(), {
      'support-chat/asha/messages',
    });
    expect(server.requests.last.queryParameters['before'], 'cursor-1');
  });

  testWidgets("Given staff chat, when the user sends a reply, then it sends once and shows", (tester) async {
    final server = FakeSupportChatServer();
    await _open(tester, server);
    expect(find.byKey(const Key('staff_chat_empty')), findsOneWidget);
    // The client can now read replies, so nothing says otherwise.
    expect(find.textContaining('cannot open Support Chat'), findsNothing);
    expect(tester.widget<IconButton>(find.byKey(_send)).onPressed, isNull);

    await _reply(tester, '  Good morning  ');
    expect(server.sent, hasLength(1));
    expect(server.sent.single['text'], 'Good morning');
    expect(
      server.sent.single['request_id'],
      matches(RegExp(r'^[A-Za-z0-9_-]{16,128}$')),
    );
    expect(find.text('Good morning'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(_send)).onPressed, isNull);
  });

  testWidgets("Given an unconfirmed reply, when it is retried, then it is kept and retried with the same ID", (
    tester,
  ) async {
    final server = FakeSupportChatServer()..sendStatus = 503;
    await _open(tester, server);
    await _reply(tester, 'Hi');
    expect(find.byKey(_sendError), findsOneWidget);
    expect(find.text('Hi'), findsOneWidget);
    // Never resent by itself.
    expect(server.sent, hasLength(1));

    server.sendStatus = 201;
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();
    expect(find.byKey(_sendError), findsNothing);
    expect(server.sent[1]['request_id'], server.sent[0]['request_id']);

    // A different message gets its own ID.
    await _reply(tester, 'Bye');
    expect(server.sent[2]['request_id'], isNot(server.sent[0]['request_id']));
  });

  testWidgets("Given a sent reply, when the reload fails, then the reply stays visible", (
    tester,
  ) async {
    final server = FakeSupportChatServer();
    await _open(tester, server);
    server.historyStatus = 500;
    await _reply(tester, 'Saved');
    expect(find.text('Saved'), findsOneWidget);
    expect(find.byKey(_sendError), findsNothing);
  });

  testWidgets("Given a locked chat, when it opens, then it has no messages or reply box", (tester) async {
    await _open(
      tester,
      FakeSupportChatServer()
        ..historyStatus = 409
        ..historyCode = 'support-chat-locked',
    );
    expect(find.byKey(const Key('staff_chat_locked')), findsOneWidget);
    expect(find.byKey(_input), findsNothing);
  });

  testWidgets("Given the user loses access, when the chat checks access, then messages already on screen are hidden", (tester) async {
    final server = FakeSupportChatServer()
      ..pages = {
        null: ([chatText('m1', 'Private')], null),
      };
    await _open(tester, server);
    expect(find.text('Private'), findsOneWidget);
    server.historyStatus = 403;
    await tester.tap(find.byTooltip('Refresh chat'));
    await tester.pumpAndSettle();
    expect(find.text('Private'), findsNothing);
    expect(find.byKey(_input), findsNothing);
    expect(
      find.text(SupportChatScreenText.staffUnavailableTitle),
      findsOneWidget,
    );
    expect(
      find.text(SupportChatScreenText.staffUnavailableMessage),
      findsOneWidget,
    );
  });

  for (final status in [403, 500]) {
    testWidgets("Given the app returns to the foreground ($status), when access is checked, then messages are hidden unless access is confirmed", (tester) async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatText('m1', 'Private')], null),
        };
      await _open(tester, server);
      expect(find.text('Private'), findsOneWidget);
      server.historyStatus = status;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Private'), findsNothing);
      expect(find.byKey(_input), findsNothing);
      // No server detail is shown.
      expect(find.textContaining('500'), findsNothing);

      server.historyStatus = 200;
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(find.text('Private'), findsOneWidget);
    });
  }

  testWidgets("Given the user is sending a message, when access is lost, then the chat is hidden", (tester) async {
    final server = FakeSupportChatServer()
      ..pages = {
        null: ([chatText('m1', 'Private')], null),
      }
      ..sendStatus = 403
      ..sendCode = 'permission-denied';
    await _open(tester, server);
    await _reply(tester, 'Hello');
    expect(find.text('Private'), findsNothing);
    expect(find.byKey(_input), findsNothing);
  });

  testWidgets("Given the staff role, when the chat shows, then staff see no client-only controls", (tester) async {
    await _open(tester, FakeSupportChatServer());
    expect(find.byKey(const Key('client_chat_emergency')), findsNothing);
    expect(find.byTooltip('Add a meal photo'), findsNothing);
  });

  test("Given a message without text or photo details, when it is sent, then it is refused", () {
    expect(
      () => SupportChatMessage.fromJson({
        ...chatText('m1', 'x'),
        'type': 'other',
      }),
      throwsFormatException,
    );
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets("Given staff chat at 320 px and 2x text, ${mode.name}, when it opens, then it fits the screen", (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _open(
        tester,
        FakeSupportChatServer()
          ..pages = {
            null: (
              [chatText('m1', 'A longer message ' * 8), chatPhoto('photo-1')],
              'cursor-1',
            ),
          },
        mode: mode,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(_send).hitTestable(), findsOneWidget);
    });
  }
}

Future<void> _reply(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(_input), text);
  await tester.pump();
  await tester.tap(find.byKey(_send));
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  FakeSupportChatServer server, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        supportChatRepositoryProvider.overrideWithValue(server.repository),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const StaffChatThreadPage(
          clientId: 'asha',
          viewerId: 'staff-1',
          clientName: 'Asha Sharma',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
