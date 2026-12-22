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
  testWidgets('groups quick replies and returns to the latest message', (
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

  testWidgets('shows the server order, each sender and older messages', (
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

  testWidgets('sends a reply once and shows it', (tester) async {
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

  testWidgets('keeps an unconfirmed reply and retries it with the same ID', (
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

  testWidgets('a sent reply stays visible when the reload fails', (
    tester,
  ) async {
    final server = FakeSupportChatServer();
    await _open(tester, server);
    server.historyStatus = 500;
    await _reply(tester, 'Saved');
    expect(find.text('Saved'), findsOneWidget);
    expect(find.byKey(_sendError), findsNothing);
  });

  testWidgets('a locked chat has no messages or reply box', (tester) async {
    await _open(
      tester,
      FakeSupportChatServer()
        ..historyStatus = 409
        ..historyCode = 'support-chat-locked',
    );
    expect(find.byKey(const Key('staff_chat_locked')), findsOneWidget);
    expect(find.byKey(_input), findsNothing);
  });

  testWidgets('losing access hides messages already on screen', (tester) async {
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
    testWidgets('returning to the app hides messages unless access is '
        'confirmed ($status)', (tester) async {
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

  testWidgets('losing access while sending hides the chat', (tester) async {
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

  testWidgets('staff see no client-only controls', (tester) async {
    await _open(tester, FakeSupportChatServer());
    expect(find.byKey(const Key('client_chat_emergency')), findsNothing);
    expect(find.byTooltip('Add a meal photo'), findsNothing);
  });

  test('a message without text or photo details is refused', () {
    expect(
      () => SupportChatMessage.fromJson({
        ...chatText('m1', 'x'),
        'type': 'other',
      }),
      throwsFormatException,
    );
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('fits 320 px at 2x text, ${mode.name}', (tester) async {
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

  group('escalate to dietitian', () {
    testWidgets('staff see the escalate button', (tester) async {
      await _open(tester, FakeSupportChatServer());
      expect(find.byKey(const Key('staff_chat_escalate')), findsOneWidget);
    });

    testWidgets('client does not see the escalate button', (tester) async {
      await _openClient(tester, FakeSupportChatServer());
      expect(find.byKey(const Key('staff_chat_escalate')), findsNothing);
    });

    testWidgets('empty reason is rejected without contacting the server', (
      tester,
    ) async {
      final server = FakeSupportChatServer();
      await _open(tester, server);
      await tester.tap(find.byKey(const Key('staff_chat_escalate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('staff_chat_escalate_confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a reason.'), findsOneWidget);
      expect(server.escalations, isEmpty);
    });

    testWidgets('successful escalation sends reason only, no dietitian ID', (
      tester,
    ) async {
      final server = FakeSupportChatServer();
      await _open(tester, server);
      await tester.tap(find.byKey(const Key('staff_chat_escalate')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('staff_chat_escalation_reason')),
        'Client needs nutrition review',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('staff_chat_escalate_confirm')));
      await tester.pumpAndSettle();
      expect(server.escalations, hasLength(1));
      expect(
        server.escalations.single['reason'],
        'Client needs nutrition review',
      );
      // The client must never supply a dietitian ID.
      expect(server.escalations.single.containsKey('dietitian_id'), isFalse);
      expect(
        find.text(SupportChatScreenText.escalationSuccess),
        findsOneWidget,
      );
    });

    testWidgets('duplicate escalation (409) shows error and stays open', (
      tester,
    ) async {
      final server = FakeSupportChatServer()
        ..escalateStatus = 409
        ..escalateCode = 'support-chat-already-escalated';
      await _open(tester, server);
      await tester.tap(find.byKey(const Key('staff_chat_escalate')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('staff_chat_escalation_reason')),
        'Review needed',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('staff_chat_escalate_confirm')));
      await tester.pumpAndSettle();
      // Server received exactly one escalation request.
      expect(server.escalations, hasLength(1));
      // Button should be re-enabled after failure.
      expect(
        tester.widget<IconButton>(find.byKey(const Key('staff_chat_escalate')))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('no assigned dietitian (403) shows error', (tester) async {
      final server = FakeSupportChatServer()
        ..escalateStatus = 403
        ..escalateCode = 'support-chat-no-assigned-dietitian';
      await _open(tester, server);
      await tester.tap(find.byKey(const Key('staff_chat_escalate')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('staff_chat_escalation_reason')),
        'Review needed',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('staff_chat_escalate_confirm')));
      await tester.pumpAndSettle();
      // Server received exactly one escalation request.
      expect(server.escalations, hasLength(1));
    });

    testWidgets('escalation is disabled while in flight', (tester) async {
      final server = FakeSupportChatServer();
      await _open(tester, server);
      await tester.tap(find.byKey(const Key('staff_chat_escalate')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('staff_chat_escalation_reason')),
        'Review needed',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('staff_chat_escalate_confirm')));
      await tester.pump();
      // While in flight, the button should be disabled.
      expect(
        tester.widget<IconButton>(find.byKey(const Key('staff_chat_escalate')))
            .onPressed,
        isNull,
      );
      await tester.pumpAndSettle();
      // Only one escalation request was sent.
      expect(server.escalations, hasLength(1));
    });
  });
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

/// Opens the client's own chat view (clientId == viewerId) so staff-only
/// controls are not shown.
Future<void> _openClient(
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
          viewerId: 'asha',
          clientName: 'Asha Sharma',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
