import 'dart:async';

import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/model/support_chat/support_chat_message.dart';
import 'package:fitnep/model/support_chat/support_chat_quick_reply.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_conversation_page.dart';
import 'package:fitnep/view/staff/pages/staff_chat_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/support_chat/support_chat_quick_replies.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/support_chat_server.dart';

const _input = Key('staff_chat_input');
const _send = Key('staff_chat_send');
const _sendError = Key('staff_chat_send_error');

Finder _inMessages(Finder finder) =>
    find.descendant(of: find.byType(ListView), matching: finder);

void main() {
  testWidgets('staff can use a starter reply before saving templates', (
    tester,
  ) async {
    final server = FakeSupportChatServer();
    await _open(tester, server);
    await tester.tap(find.text('Quick replies'));
    await tester.pumpAndSettle();
    expect(find.text('Starter replies'), findsOneWidget);
    expect(find.text('Manage replies'), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, 'Ask for an update'));
    await tester.pumpAndSettle();
    final input = tester.widget<TextField>(find.byKey(_input));
    expect(input.controller!.text, 'How have things been going this week?');
    expect(server.sent, isEmpty);
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();
    expect(server.sent.single['text'], 'How have things been going this week?');
  });

  testWidgets('assigned dietitian edits a saved reply before sending it', (
    tester,
  ) async {
    final server =
        FakeSupportChatServer(senderId: 'dietitian-1', senderRole: 'dietitian')
          ..escalation = {
            'client_id': 'asha',
            'client_name': 'Asha Sharma',
            'escalated_at': '2026-12-15T04:00:00.000Z',
            'status': 'in_progress',
            'reason': 'Needs a follow-up.',
          };
    await _open(
      tester,
      server,
      role: FitNepRole.dietitian,
      quickReplies: [
        const SupportChatQuickReply(
          id: 'review',
          title: 'Review options',
          text: 'Let’s review your options.',
          revision: 1,
        ),
      ],
    );
    expect(find.byTooltip('Add attachment'), findsNothing);
    expect(find.byTooltip('Record voice message'), findsNothing);
    await tester.tap(find.text('Quick replies'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Review options'));
    await tester.pumpAndSettle();
    final field = find.byKey(_input);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Let’s review your options.',
    );
    expect(server.sent, isEmpty);
    const edited = 'Let’s review breakfast options on Friday.';
    final holdSend = server.holdNextSend = Completer<void>();
    final holdRefresh = Completer<void>();
    addTearDown(() {
      if (!holdSend.isCompleted) holdSend.complete();
      if (!holdRefresh.isCompleted) holdRefresh.complete();
    });

    await tester.enterText(field, edited);
    await tester.tap(find.byKey(_send));
    await tester.pump();

    expect(_inMessages(find.text(edited)), findsOneWidget);
    expect(find.byTooltip('Sending message'), findsOneWidget);
    expect(find.byTooltip('Sent'), findsNothing);

    server.holdNextHistory = holdRefresh;
    holdSend.complete();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(server.sent.single['text'], edited);
    expect(find.byTooltip('Sending message'), findsNothing);
    expect(find.byTooltip('Sent'), findsOneWidget);
    expect(_inMessages(find.text(edited)), findsOneWidget);

    holdRefresh.complete();
    await tester.pumpAndSettle();
    server.seenByRecipient.add(server.pages[null]!.$1.last['id'] as String);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Seen'), findsOneWidget);

    server.escalation!['status'] = 'resolved';
    await tester.tap(find.byTooltip('Refresh chat'));
    await tester.pumpAndSettle();
    expect(find.byKey(_input), findsNothing);
    expect(find.text('This escalation has been resolved.'), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'inserts a quick reply into the existing draft in ${mode.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final server = FakeSupportChatServer()
          ..pages = {
            null: ([chatText('question', 'How should I check in?')], null),
          };
        const firstReply = SupportChatQuickReply(
          id: 'first',
          title: 'Weekly check-in',
          text: 'How was your week?',
          revision: 1,
        );
        const fourthReply = SupportChatQuickReply(
          id: 'fourth',
          title: 'Meal update',
          text: 'How have meals been going?',
          revision: 1,
        );
        await _open(
          tester,
          server,
          mode: mode,
          textScale: 2,
          quickReplies: [
            firstReply,
            const SupportChatQuickReply(
              id: 'second',
              title: 'Consultation',
              text: 'Please confirm.',
              revision: 1,
            ),
            const SupportChatQuickReply(
              id: 'third',
              title: 'Follow-up',
              text: 'I will follow up.',
              revision: 1,
            ),
            fourthReply,
          ],
        );
        await tester.longPress(find.text('How should I check in?'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reply'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Cancel reply'), findsOneWidget);

        final input = find.byKey(_input);
        final controller = tester.widget<TextField>(input).controller!;
        await tester.enterText(input, 'Hi there');
        controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 3,
        );
        await tester.pumpAndSettle();

        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        await tap(find.text('Quick replies'));
        expect(find.byType(ActionChip), findsNWidgets(3));
        expect(find.text('Meal update'), findsNothing);
        if (mode == ThemeMode.light) {
          await tap(find.widgetWithText(ActionChip, 'Weekly check-in'));
        } else {
          await tap(find.text('Browse all'));
          final search = find.widgetWithText(TextField, 'Search by title');
          await tester.enterText(search, ' MEAL ');
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byType(FitSheetBody),
              matching: find.text('Weekly check-in'),
            ),
            findsNothing,
          );
          await tap(find.text('Meal update'));
        }
        final inserted = mode == ThemeMode.light
            ? firstReply.text
            : fourthReply.text;
        expect(controller.text, 'Hi $inserted there');
        final caret = controller.selection.extentOffset;
        expect(caret, 'Hi $inserted'.length);
        expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
        expect(find.byTooltip('Cancel reply'), findsOneWidget);
        expect(server.sent, isEmpty);
        const detail = ' Please add a meal photo.';
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: controller.text.replaceRange(caret, caret, detail),
            selection: TextSelection.collapsed(offset: caret + detail.length),
          ),
        );
        await tester.pumpAndSettle();
        await tap(find.byKey(_send));
        expect(server.sent.single['text'], 'Hi $inserted$detail there');
        expect(server.sent.single['reply_to_message_id'], 'question');
        expect(tester.takeException(), isNull);
      },
    );
  }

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
    expect(_inMessages(find.text('Asha Sharma')), findsNothing);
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
    expect(_inMessages(find.text('Asha Sharma')), findsOneWidget);
    expect(find.textContaining('Asha Sharma ·'), findsOneWidget);
    expect(find.text('Mina · Staff'), findsOneWidget);
    expect(find.byTooltip('Sent'), findsOneWidget);

    await tester.tap(find.text('Load older messages'));
    await tester.pumpAndSettle();
    expect(y('Hello'), lessThan(y('Is tea allowed?')));
    expect(find.text('Load older messages'), findsNothing);
    expect(server.requests.map((request) => request.path).toSet(), {
      'support-chat/asha/messages',
      'support-chat/asha/escalation',
      'support-chat/asha/receipts',
    });
    final lastHistory = server.requests.lastWhere(
      (r) => r.path.endsWith('/messages'),
    );
    expect(lastHistory.queryParameters['before'], 'cursor-1');
  });

  testWidgets('sends a reply once and shows it', (tester) async {
    final server = FakeSupportChatServer();
    await _open(tester, server);
    expect(find.byKey(const Key('staff_chat_empty')), findsOneWidget);
    // The client can now read replies, so nothing says otherwise.
    expect(find.textContaining('cannot open Support Chat'), findsNothing);
    expect(find.byTooltip('Record voice message'), findsOneWidget);

    await _reply(tester, '  Good morning  ');
    expect(server.sent, hasLength(1));
    expect(server.sent.single['text'], 'Good morning');
    expect(
      server.sent.single['request_id'],
      matches(RegExp(r'^[A-Za-z0-9_-]{16,128}$')),
    );
    expect(find.text('Good morning'), findsOneWidget);
    expect(find.byTooltip('Record voice message'), findsOneWidget);
  });

  testWidgets('keeps an unconfirmed reply and retries it with the same ID', (
    tester,
  ) async {
    final server = FakeSupportChatServer()..sendStatus = 503;
    await _open(tester, server);
    await _reply(tester, 'Hi');
    expect(find.byTooltip('Sending message'), findsNothing);
    expect(_inMessages(find.text('Hi')), findsNothing);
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

  testWidgets(
    'a refresh removes a hidden meal-photo quote and keeps the draft',
    (tester) async {
      final server = FakeSupportChatServer()
        ..pages = {
          null: ([chatPhoto('photo-1'), chatText('m1', 'Client update')], null),
        };
      await _open(tester, server);
      await tester.drag(find.text('View meal photo'), const Offset(180, 0));
      await tester.pumpAndSettle();
      final quote = find.byKey(const Key('staff_chat_reply_draft'));
      expect(quote, findsOneWidget);

      await tester.enterText(find.byKey(_input), 'I can help with that');
      server.pages[null] = ([chatText('m1', 'Client update')], null);
      await tester.tap(find.byTooltip('Refresh chat'));
      await tester.pumpAndSettle();
      expect(quote, findsNothing);
      expect(find.text('View meal photo'), findsNothing);
      expect(find.text('I can help with that'), findsOneWidget);

      await tester.tap(find.byKey(_send));
      await tester.pumpAndSettle();
      expect(server.sent.single['text'], 'I can help with that');
      expect(server.sent.single['reply_to_message_id'], isNull);
    },
  );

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
      expect(
        find.byTooltip('Record voice message').hitTestable(),
        findsOneWidget,
      );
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
  List<SupportChatQuickReply> quickReplies = const [],
  FitNepRole role = FitNepRole.staff,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        supportChatRepositoryProvider.overrideWithValue(server.repository),
        routeSessionProvider.overrideWith(
          (ref) async => (
            uid: server.senderId,
            role: role,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          ),
        ),
        supportChatQuickRepliesProvider.overrideWith((ref, uid) async {
          expect(uid, server.senderId);
          return quickReplies;
        }),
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
        home: role == FitNepRole.dietitian
            ? const DietitianConversationPage(clientId: 'asha')
            : const StaffChatThreadPage(
                clientId: 'asha',
                viewerId: 'staff-1',
                clientName: 'Asha Sharma',
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
