import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/model/support_chat/queued_support_message.dart';
import 'package:fitnep/model/support_chat/support_chat_escalation_status.dart';
import 'package:fitnep/model/support_chat/support_conversation.dart';
import 'package:fitnep/model/support_chat/support_message.dart';
import 'package:fitnep/repo/support_chat/support_chat_firestore_repository.dart';
import 'package:fitnep/repo/support_chat/support_message_queue_store.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/client/pages/client_support_chat_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/support_chat/support_chat_firestore_controller.dart';
import 'package:fitnep/viewmodel/support_chat/support_message_queue_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake [FirebaseAuth] with no signed-in user.
class _FakeFirebaseAuth extends Fake implements FirebaseAuth {
  @override
  User? get currentUser => null;
}

/// A minimal fake [SupportChatFirestoreRepository] for widget tests.
class _FakeFirestoreRepo extends Fake implements SupportChatFirestoreRepository {
  _FakeFirestoreRepo({this.messages = const <SupportMessage>[]});

  final List<SupportMessage> messages;
  final List<String> sentTexts = [];

  @override
  Future<SupportConversation> getOrCreateConversation(String clientId) async {
    return SupportConversation(
      id: clientId,
      clientId: clientId,
      staffId: null,
      createdAt: DateTime(2026, 12, 15, 4, 0),
      updatedAt: DateTime(2026, 12, 15, 4, 0),
    );
  }

  @override
  Stream<List<SupportMessage>> messagesStream(String conversationId) {
    return Stream.value(List<SupportMessage>.from(messages));
  }

  @override
  Future<SupportMessage> sendMessage({
    required String conversationId,
    required String text,
    String? messageId,
    DateTime? createdAt,
    String? senderId,
    String? senderRole,
    String? senderName,
  }) async {
    sentTexts.add(text);
    return SupportMessage(
      id: messageId ?? 'server-${DateTime.now().millisecondsSinceEpoch}',
      conversationId: conversationId,
      senderId: senderId ?? 'asha',
      senderRole: senderRole ?? 'client',
      senderName: senderName ?? 'Asha Sharma',
      createdAt: createdAt ?? DateTime.now(),
      text: text,
    );
  }

  @override
  Future<void> markConversationRead({
    required String conversationId,
    required String participantUid,
  }) async {}

  @override
  Future<SupportChatEscalationResult> escalateToDietitian({
    required String conversationId,
    required String reason,
  }) async {
    return SupportChatEscalationResult(
      escalationId: 'esc-1',
      dietitianId: 'dietitian-1',
      conversationId: conversationId,
    );
  }

  @override
  Stream<SupportConversation?> conversationStream(String clientId) {
    return Stream.value(
      SupportConversation(
        id: clientId,
        clientId: clientId,
        staffId: null,
        dietitianId: null,
        createdAt: DateTime(2026, 12, 15, 4, 0),
        updatedAt: DateTime(2026, 12, 15, 4, 0),
        status: SupportChatEscalationStatus.notEscalated,
      ),
    );
  }

  @override
  Stream<List<SupportConversation>> conversationsStream() {
    return Stream.value(const <SupportConversation>[]);
  }
}

void main() {
  testWidgets('shows messages with sender names and timestamps', (
    tester,
  ) async {
    final repo = _FakeFirestoreRepo(
      messages: [
        SupportMessage(
          id: 'm1',
          conversationId: 'asha',
          senderId: 'asha',
          senderRole: 'client',
          senderName: 'Asha Sharma',
          createdAt: DateTime(2026, 12, 15, 4, 0),
          text: 'Is tea allowed?',
        ),
        SupportMessage(
          id: 'm2',
          conversationId: 'asha',
          senderId: 'staff-1',
          senderRole: 'staff',
          senderName: 'Hari',
          createdAt: DateTime(2026, 12, 15, 4, 1),
          text: 'Yes, without sugar.',
        ),
      ],
    );
    await _open(tester, repo);
    expect(find.text('Is tea allowed?'), findsOneWidget);
    expect(find.text('Yes, without sugar.'), findsOneWidget);
    expect(find.textContaining('Hari · Staff'), findsOneWidget);
    expect(find.textContaining('You'), findsOneWidget);
  });

  testWidgets('shows empty state when no messages', (tester) async {
    await _open(tester, _FakeFirestoreRepo());
    expect(find.text('No messages yet'), findsOneWidget);
    expect(
      find.textContaining('Messages with your FitNep support staff will appear here.'),
      findsOneWidget,
    );
  });

  testWidgets('shows emergency notice', (tester) async {
    await _open(tester, _FakeFirestoreRepo());
    expect(find.textContaining('Not for emergencies'), findsOneWidget);
  });

  testWidgets('shows escalation progress card when escalated', (tester) async {
    final repo = _FakeFirestoreRepo();
    // Override the conversation stream to return an escalated conversation
    await _openWithConversation(tester, repo, SupportChatEscalationStatus.escalated);
    expect(find.text('Dietitian Assistance'), findsOneWidget);
    expect(find.text('Escalated'), findsOneWidget);
  });

  testWidgets('shows in progress status', (tester) async {
    final repo = _FakeFirestoreRepo();
    await _openWithConversation(tester, repo, SupportChatEscalationStatus.inProgress);
    expect(find.text('Dietitian Assistance'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);
  });

  testWidgets('shows resolved status', (tester) async {
    final repo = _FakeFirestoreRepo();
    await _openWithConversation(tester, repo, SupportChatEscalationStatus.resolved);
    expect(find.text('Dietitian Assistance'), findsOneWidget);
    expect(find.text('Resolved'), findsOneWidget);
  });

  testWidgets('does not show escalation card when not escalated', (tester) async {
    await _open(tester, _FakeFirestoreRepo());
    expect(find.text('Dietitian Assistance'), findsNothing);
  });

  testWidgets('shows send button when message entered', (tester) async {
    await _open(tester, _FakeFirestoreRepo());
    await tester.enterText(
      find.byType(TextField).first,
      'Hello',
    );
    await tester.pump();
    expect(find.byTooltip('Send message').hitTestable(), findsOneWidget);
  });

  testWidgets('tapping send transmits the typed message', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final repo = _FakeFirestoreRepo();
    await _open(tester, repo);

    await tester.enterText(find.byType(TextField).first, 'Hello support');
    await tester.pump();
    final sendButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Send message',
      ),
    );
    expect(sendButton.onPressed, isNotNull);

    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();

    expect(repo.sentTexts, contains('Hello support'));
    expect(await SupportMessageQueueStore().read('asha'), isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      isEmpty,
    );
  });

  testWidgets('send button disabled when empty', (tester) async {
    await _open(tester, _FakeFirestoreRepo());
    expect(
      tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton && widget.onPressed == null,
        ),
      ).onPressed,
      isNull,
    );
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('fits 320 px at 2x text, ${mode.name}', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _open(tester, _FakeFirestoreRepo(), mode: mode, textScale: 2);
      expect(tester.takeException(), isNull);
      expect(find.byType(TextField), findsOneWidget);
    });
  }
}

Future<void> _open(
  WidgetTester tester,
  _FakeFirestoreRepo repo, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  await _openWithConversation(tester, repo, SupportChatEscalationStatus.notEscalated,
      mode: mode, textScale: textScale);
}

Future<void> _openWithConversation(
  WidgetTester tester,
  _FakeFirestoreRepo repo,
  SupportChatEscalationStatus status, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        firebaseInitializationProvider.overrideWithValue(
          const AsyncData(null),
        ),
        firebaseAuthProvider.overrideWithValue(_FakeFirebaseAuth()),
        supportChatFirestoreRepositoryProvider.overrideWithValue(repo),
        supportConversationProvider(
          'asha',
        ).overrideWithValue(AsyncData(
          SupportConversation(
            id: 'asha',
            clientId: 'asha',
            staffId: null,
            dietitianId: null,
            createdAt: DateTime(2026, 12, 15, 4, 0),
            updatedAt: DateTime(2026, 12, 15, 4, 0),
            status: status,
          ),
        )),
        supportMessageQueueSyncProvider('asha').overrideWithValue(null),
        supportThreadProvider('asha').overrideWithValue(
          [
            for (final message in repo.messages)
              (message: message, deliveryState: null as SupportMessageDeliveryState?),
          ],
        ),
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
        home: const ClientSupportChatPage(clientId: 'asha'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
