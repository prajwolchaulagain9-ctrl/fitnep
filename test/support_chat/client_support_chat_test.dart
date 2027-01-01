import 'dart:typed_data';

import 'package:fitnep/support_chat/models/support_chat_text.dart';
import 'package:fitnep/support_chat/models/support_chat_attachment_draft.dart';
import 'package:fitnep/support_chat/data/support_chat_attachment_picker.dart';
import 'package:fitnep/support_chat/data/support_chat_repository.dart';
import 'package:fitnep/support_chat/data/support_chat_voice_recorder.dart';
import 'package:fitnep/client/screens/client_support_chat_page.dart';
import 'package:fitnep/client/screens/client_staff_support_page.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';

import '../support/support_chat_server.dart';

const _input = Key('client_chat_input');
const _send = Key('client_chat_send');
const _attachments = Key('client_chat_attachments');
const _emergency = Key('client_chat_emergency');
const _sharingOff = Key('client_chat_sharing_off');

FakeSupportChatServer _clientServer() => FakeSupportChatServer(
  senderId: 'asha',
  senderRole: 'client',
  senderName: 'Asha Sharma',
);

class _VoiceRecorder extends Fake implements SupportChatVoiceRecorder {
  var closed = false;

  @override
  Future<void> start() async {}

  @override
  Future<SupportChatAttachmentDraft> finish() async =>
      SupportChatAttachmentDraft(
        fileName: 'Voice message.wav',
        contentType: 'audio/wav',
        bytes: Uint8List(48),
        requestId: 'voice-test-unique-1',
      );

  @override
  Future<void> dispose() async => closed = true;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'Given staff replies, when the client opens chat, then they can read replies and send a message',
    (tester) async {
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
      expect(find.text('Hari · Staff'), findsOneWidget);
      expect(find.text('Quick replies'), findsOneWidget);
      expect(find.text('Suggested replies'), findsNothing);
      expect(find.byTooltip('Sent'), findsOneWidget);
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
        'support-chat/asha/escalation',
        'support-chat/asha/receipts',
      });
    },
  );

  // Nobody can delete a message for everyone (owner decision). The escalation
  // events are for the dietitian only, so the client's app must not request
  // them.
  testWidgets(
    'Given seen messages, when the client deletes one privately, then no escalation events are requested',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [
              {
                ...chatText('own', 'A message I sent'),
                'seen_by_recipient': true,
              },
            ],
            null,
          ),
        };
      await _open(tester, server);
      await tester.longPress(find.text('A message I sent'));
      await tester.pumpAndSettle();
      expect(find.text('Copy message'), findsOneWidget);
      expect(find.text('Delete for me'), findsOneWidget);
      expect(find.text('Delete for everyone'), findsNothing);
      expect(
        server.requests.where((request) => request.path.endsWith('/audit')),
        isEmpty,
      );
    },
  );

  // Editing is allowed shortly after sending; deleting only ever hides the
  // message from the person who chose it.
  testWidgets(
    'Given a recent unseen message, when the client manages it, then editing and private deletion are available',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [
              {
                ...chatText('own', 'A new message'),
                'created_at': DateTime.now().toUtc().toIso8601String(),
              },
            ],
            null,
          ),
        };
      await _open(tester, server);
      await tester.longPress(find.text('A new message'));
      await tester.pumpAndSettle();
      expect(find.text('Edit message'), findsOneWidget);
      expect(find.text('Delete for me'), findsOneWidget);
      expect(find.text('Delete for everyone'), findsNothing);
      await tester.tap(find.text('Edit message'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'A new message'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save edit'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextFormField), 'An edited message');
      await tester.pump();
      await tester.tap(find.text('Save edit'));
      await tester.pumpAndSettle();
      expect(find.text('An edited message'), findsOneWidget);
      expect(find.textContaining('Edited ·'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(_input)).controller!.text, '');

      await tester.longPress(find.text('An edited message'));
      await tester.pumpAndSettle();
      expect(find.text('Delete for everyone'), findsNothing);
      await tester.tap(find.text('Delete for me'));
      await tester.pumpAndSettle();
      expect(
        find.text('This removes the message from your chat only.'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Delete for me'));
      await tester.pumpAndSettle();
      expect(find.text('An edited message'), findsNothing);
      final updates = server.requests.where(
        (request) => request.method == 'PATCH',
      );
      expect(updates.map((request) => request.data), [
        {'action': 'edit', 'text': 'An edited message'},
        {'action': 'hide'},
      ]);
    },
  );

  // The same account can be open on two devices, so a message hidden on one has
  // to disappear from the other.
  testWidgets(
    'Given an open chat, when a sent message is removed elsewhere, then the chat refreshes',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: (
            [chatText('removed', 'Original'), chatText('newer', 'Still here')],
            null,
          ),
        };
      await _open(tester, server);
      server.pages[null] = ([chatText('newer', 'Still here')], null);
      server.visibilityRevision++;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Original'), findsNothing);
      expect(find.text('Still here'), findsOneWidget);
    },
  );

  // The chat opens with the first published plan. Until then the app must not
  // even ask for messages.
  testWidgets(
    'Given no published plan, when the client opens chat, then access is locked',
    (tester) async {
      final server = _clientServer()..locked = true;
      await _open(tester, server);
      expect(find.byKey(const Key('client_chat_locked')), findsOneWidget);
      expect(find.text(SupportChatScreenText.lockedTitle), findsOneWidget);
      expect(find.text(SupportChatScreenText.lockedMessage), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Quick replies'), findsNothing);
      expect(server.historyReads, 0);
    },
  );

  // Turning sharing off ends access for staff, but the client never loses their
  // own history.
  testWidgets(
    'Given sharing turned off, when the client opens chat, then messages are readable but sending is disabled',
    (tester) async {
      final server = _clientServer()
        ..canSend = false
        ..pages = {
          null: ([chatText('m1', 'Earlier message')], null),
        };
      await _open(tester, server);
      expect(find.text('Earlier message'), findsOneWidget);
      expect(find.byKey(_sharingOff), findsOneWidget);
      expect(find.byKey(_attachments), findsNothing);
      expect(find.text(SupportChatScreenText.sharingOff), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Quick replies'), findsNothing);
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
    },
  );

  // A photo message hides through its own message ID; mixing it up with the
  // photo's ID would hide the wrong one or fail.
  testWidgets(
    'Given several meal photos, when the client deletes one privately, then the others remain',
    (tester) async {
      final server = _clientServer()
        ..pages = {
          null: ([chatPhoto('photo-1'), chatPhoto('photo-2')], null),
        };
      await _open(tester, server);
      // The chat is built from the newest message up.
      await tester.longPress(find.text('View meal photo').first);
      await tester.pumpAndSettle();
      expect(find.text('Delete for everyone'), findsNothing);
      await tester.tap(find.text('Delete for me'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete for me'));
      await tester.pumpAndSettle();
      final change = server.requests.singleWhere(
        (request) => request.method == 'PATCH',
      );
      expect(change.path, endsWith('/messages/message-of-photo-2'));
      expect(change.data, {'action': 'hide'});
      await tester.tap(find.text('View meal photo'));
      await tester.pumpAndSettle();
      expect(find.text('photo photo-1'), findsOneWidget);
    },
  );
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeSupportChatServer server, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  SupportChatAttachmentPicker? attachmentPicker,
  _VoiceRecorder? voiceRecorder,
  bool dashboardEntry = false,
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
        builder: (_, _) => dashboardEntry
            ? const ClientStaffSupportPage(clientId: 'asha')
            : const ClientSupportChatPage(clientId: 'asha'),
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
        if (voiceRecorder != null)
          supportChatVoiceRecorderProvider.overrideWithValue(
            () => voiceRecorder,
          ),
        if (attachmentPicker != null)
          supportChatAttachmentPickerProvider.overrideWithValue(
            attachmentPicker,
          ),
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
  return ProviderScope.containerOf(
    tester.element(find.byType(ClientSupportChatPage)),
  );
}
