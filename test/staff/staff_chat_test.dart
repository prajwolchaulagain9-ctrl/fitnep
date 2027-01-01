import 'package:fitnep/support_chat/models/support_chat_text.dart';
import 'package:fitnep/support_chat/models/support_chat_quick_reply.dart';
import 'package:fitnep/support_chat/data/support_chat_repository.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/dietitian/screens/dietitian_conversation_page.dart';
import 'package:fitnep/staff/screens/staff_chat_page.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/support_chat/providers/support_chat_quick_replies.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/support_chat_server.dart';

const _input = Key('staff_chat_input');

void main() {
  group('escalating a concern', () {
    const submit = Key('chat_escalation_submit');
    const reason = Key('chat_escalation_reason');
    Finder choice(String id) => find.byKey(Key('chat_escalation_message_$id'));
    FakeSupportChatServer thread() => FakeSupportChatServer()
      ..pages = {
        null: (
          [
            chatText('m1', 'Breakfast makes me unwell'),
            chatText('m2', 'Hello', sender: 'staff-1', role: 'staff'),
            chatText('m3', 'An answer', sender: 'd1', role: 'dietitian'),
            chatPhoto('photo-1'),
            chatText('m4', 'Can I swap the oats?'),
          ],
          null,
        ),
      };
    Future<void> openForm(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('chat_escalate_concern')));
      await tester.pumpAndSettle();
    }

    Future<void> tapShown(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    // Privacy: the dietitian receives what staff chose and nothing more, so no
    // message may be selected beforehand.
    testWidgets(
      'Given selected client messages, when staff escalate the chat, then only those messages and the reason are shared',
      (tester) async {
        final server = thread();
        await _open(tester, server);
        await openForm(tester);
        expect(
          find.text(SupportChatScreenText.escalateMessage),
          findsOneWidget,
        );
        // Only the client's own text messages are offered, none chosen.
        expect(
          tester
              .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
              .map((tile) => (tile.key, tile.value)),
          [
            (const Key('chat_escalation_message_m4'), false),
            (const Key('chat_escalation_message_m1'), false),
          ],
        );
        expect(
          tester.widget<FilledButton>(find.byKey(submit)).onPressed,
          isNull,
        );
        await tester.enterText(find.byKey(reason), ' Unwell after breakfast ');
        await tester.pumpAndSettle();
        expect(find.text('Share the reason only'), findsOneWidget);
        await tapShown(tester, choice('m1'));
        expect(find.text('Share the reason and 1 message'), findsOneWidget);
        await tapShown(tester, find.byKey(submit));
        expect(server.escalationChanges.single.$1, 'escalate');
        expect(server.escalationChanges.single.$2, {
          'reason': 'Unwell after breakfast',
          'message_ids': ['m1'],
        });
        expect(find.byKey(submit), findsNothing);
        expect(
          find.text(
            'Concern sent to the dietitian. The client has been notified.',
          ),
          findsOneWidget,
        );
      },
    );
  });

  // Staff who are taken off a client must not keep reading a conversation that
  // was already open.
  testWidgets(
    'Given visible chat messages, when staff lose access, then the messages disappear',
    (tester) async {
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
    },
  );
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
