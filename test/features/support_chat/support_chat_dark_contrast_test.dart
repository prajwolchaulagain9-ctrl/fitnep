import 'dart:async';

import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/client/pages/client_support_chat_page.dart';
import 'package:fitnep/view/support_chat/widgets/support_chat_file_card.dart';
import 'package:fitnep/view/support_chat/widgets/support_chat_quick_reply_chips.dart';
import 'package:fitnep/view/support_chat/widgets/support_chat_reply.dart';
import 'package:fitnep/view/support_chat/widgets/support_chat_voice_player.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/support_chat_server.dart';
import '../../support/theme_colors.dart';

typedef _Expected = ({
  Color chipText,
  Color chipFill,
  Color ownPanel,
  Color otherPanel,
  Color ownBubble,
  Color playFill,
  Color playIcon,
});

// Light mode as it was before the dark mode refinement of 2026-12-26.
const Map<Brightness, _Expected> _colors = {
  Brightness.light: (
    chipText: Color(0xFF242A20),
    chipFill: Color(0xFFE8EDDF),
    ownPanel: Color(0xFFEDF0E4),
    otherPanel: Color(0xFFEDF0E4),
    ownBubble: Color(0xFFE8F0F6),
    playFill: Color(0xFFEEE8F5),
    playIcon: Color(0xFF565F52),
  ),
  Brightness.dark: (
    chipText: Color(0xFFE6EAE8),
    chipFill: Color(0xFF2F3533),
    ownPanel: Color(0xFF141615),
    otherPanel: Color(0xFF262B29),
    ownBubble: Color(0xFF1C2B39),
    playFill: Color(0xFF263D32),
    playIcon: Color(0xFF6FCF97),
  ),
};

/// A PDF that answers another message, sent by the client or by staff.
Map<String, dynamic> _pdfReply(String id, {required bool own}) => {
  ...chatText(
    id,
    'Unused text',
    sender: own ? 'asha' : 'staff-1',
    role: own ? 'client' : 'staff',
  ),
  'type': 'attachment',
  'attachment': {
    'file_name': '$id.pdf',
    'content_type': 'application/pdf',
    'size_bytes': 510,
  },
  'reply_to': {
    'message_id': 'original-$id',
    'sender_id': 'someone',
    'sender_name': 'Quoted name',
    'excerpt': 'Quoted text for $id',
  },
}..remove('text');

Color _cardColor(WidgetTester tester, Finder card) => tester
    .widget<Material>(
      find.descendant(of: card, matching: find.byType(Material)).first,
    )
    .color!;

Color _quoteColor(WidgetTester tester, Finder quote) {
  final box = tester.widget<DecoratedBox>(
    find.descendant(of: quote, matching: find.byType(DecoratedBox)).first,
  );
  return (box.decoration as BoxDecoration).color!;
}

void _expectReadable(WidgetTester tester, Finder panel, Color background) {
  final texts = tester.renderObjectList<RenderParagraph>(
    find.descendant(of: panel, matching: find.byType(RichText)),
  );
  expect(texts, isNotEmpty);
  for (final text in texts) {
    expect(
      contrast(text.text.style!.color!, background),
      greaterThanOrEqualTo(4.5),
      reason: text.text.toPlainText(),
    );
  }
}

/// Answers the audio plugin. Creating the player waits for [ready].
void _mockAudio(WidgetTester tester, Completer<void> ready) {
  final messenger = tester.binding.defaultBinaryMessenger;
  const channel = MethodChannel('xyz.luan/audioplayers');
  const global = MethodChannel('xyz.luan/audioplayers.global');
  const globalEvents = EventChannel('xyz.luan/audioplayers.global/events');
  MockStreamHandlerEventSink? events;
  messenger.setMockMethodCallHandler(global, (_) async => null);
  messenger.setMockStreamHandler(
    globalEvents,
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  messenger.setMockMethodCallHandler(channel, (call) async {
    final id = (call.arguments as Map)['playerId'] as String;
    if (call.method == 'create') {
      messenger.setMockStreamHandler(
        EventChannel('xyz.luan/audioplayers/events/$id'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            events = sink;
          },
        ),
      );
      await ready.future;
    }
    if (call.method.startsWith('setSource')) {
      events!.success({'event': 'audio.onPrepared', 'value': true});
    }
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(global, null);
    messenger.setMockStreamHandler(globalEvents, null);
  });
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final MapEntry(key: brightness, value: expected) in _colors.entries) {
    final theme = brightness == Brightness.dark
        ? AppTheme.dark
        : AppTheme.light;
    final mode = '${brightness.name} mode';

    Future<void> pump(WidgetTester tester, Widget body) => tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(body: body),
      ),
    );

    testWidgets(
      'Given quick replies in $mode, then their text is readable and the chips keep their fill',
      (tester) async {
        String? inserted;
        await pump(
          tester,
          SupportChatClientPrompts(onInsert: (text) => inserted = text),
        );
        final labels = find.descendant(
          of: find.byType(ActionChip),
          matching: find.byType(RichText),
        );
        expect(labels, findsNWidgets(5));
        for (final label in tester.renderObjectList<RenderParagraph>(labels)) {
          expect(label.text.style!.color, expected.chipText);
        }
        expect(
          contrast(expected.chipText, expected.chipFill),
          greaterThanOrEqualTo(4.5),
        );
        expect(theme.chipTheme.backgroundColor, expected.chipFill);
        final chip = tester.widget<ActionChip>(find.byType(ActionChip).first);
        expect(chip.backgroundColor, isNull);
        expect(chip.side, isNull);
        await tester.tap(find.text('Swap a meal'));
        expect(inserted, 'Can I swap a meal in my plan?');

        // Sending is not possible: the chips are off and look as before.
        await pump(tester, const SupportChatClientPrompts(onInsert: null));
        await tester.pumpAndSettle();
        for (final label in tester.renderObjectList<RenderParagraph>(labels)) {
          expect(label.text.style!.color, theme.colorScheme.onSurface);
        }
      },
    );

    testWidgets(
      'Given files and quotes in $mode, then only those in the own bubble use the background surface',
      (tester) async {
        // The smallest supported phone with the largest text.
        tester.view.physicalSize = const Size(320, 2600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final server =
            FakeSupportChatServer(
                senderId: 'asha',
                senderRole: 'client',
                senderName: 'Asha Sharma',
              )
              ..pages = {
                null: (
                  [
                    _pdfReply('mine', own: true),
                    _pdfReply('staff', own: false),
                  ],
                  null,
                ),
              };
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              supportChatRepositoryProvider.overrideWithValue(
                server.repository,
              ),
            ],
            child: MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery.withClampedTextScaling(
                minScaleFactor: 2,
                maxScaleFactor: 2,
                child: child!,
              ),
              home: const ClientSupportChatPage(clientId: 'asha'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        for (final (id, panel) in [
          ('mine', expected.ownPanel),
          ('staff', expected.otherPanel),
        ]) {
          final message = find.byKey(ValueKey(id));
          final card = find.descendant(
            of: message,
            matching: find.byType(SupportChatFileCard),
          );
          final quote = find.descendant(
            of: message,
            matching: find.byType(SupportChatQuote),
          );
          expect(_cardColor(tester, card), panel, reason: 'file, $id');
          expect(_quoteColor(tester, quote), panel, reason: 'quote, $id');
          expect(
            find.descendant(of: card, matching: find.text('$id.pdf')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: card, matching: find.text('510 B · PDF')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: quote,
              matching: find.text('Quoted text for $id'),
            ),
            findsOneWidget,
          );
          _expectReadable(tester, card, panel);
          _expectReadable(tester, quote, panel);
        }
        expect(theme.colorScheme.tertiaryContainer, expected.ownBubble);

        // The reply preview above the message field is not in a bubble.
        await tester.longPress(find.text('mine.pdf'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reply'));
        await tester.pumpAndSettle();
        final preview = find.ancestor(
          of: find.byTooltip('Cancel reply'),
          matching: find.byType(SupportChatQuote),
        );
        expect(_quoteColor(tester, preview), expected.otherPanel);
      },
    );
  }

  // One test for both modes: the audio plugin is set up only once per process.
  testWidgets(
    'Given a voice message in either mode, when it loads, plays, pauses or fails, then its button keeps its colours and meaning',
    (tester) async {
      for (final MapEntry(key: brightness, value: expected)
          in _colors.entries) {
        final theme = brightness == Brightness.dark
            ? AppTheme.dark
            : AppTheme.light;
        Future<void> openPlayer() => tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(body: SupportChatVoicePlayer(bytes: Uint8List(48))),
          ),
        );
        var ready = Completer<void>();
        _mockAudio(tester, ready);
        final button = find.byType(IconButton);
        // Playing asks for frames without end, so it never settles.
        Future<void> settle() async {
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        // Compared as drawn: opacities are rounded to 8 bits.
        ({int fill, int icon}) shown() => (
          fill: tester
              .widget<Material>(
                find
                    .descendant(of: button, matching: find.byType(Material))
                    .first,
              )
              .color!
              .toARGB32(),
          icon: IconTheme.of(
            tester.element(
              find.descendant(of: button, matching: find.byType(Icon)),
            ),
          ).color!.toARGB32(),
        );
        final enabled = (
          fill: expected.playFill.toARGB32(),
          icon: expected.playIcon.toARGB32(),
        );

        await openPlayer();
        expect(find.byTooltip('Play recording'), findsOneWidget);
        expect(shown(), enabled);
        expect(
          contrast(expected.playIcon, expected.playFill),
          greaterThanOrEqualTo(4.5),
        );

        // Loading: Material's own disabled colours.
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.widget<IconButton>(button).onPressed, isNull);
        final onSurface = theme.colorScheme.onSurface;
        expect(shown(), (
          fill: onSurface.withValues(alpha: .12).toARGB32(),
          icon: onSurface.withValues(alpha: .38).toARGB32(),
        ));

        ready.complete();
        await settle();
        expect(find.byTooltip('Pause recording'), findsOneWidget);
        expect(shown(), enabled);
        await tester.tap(button);
        await settle();
        expect(find.byTooltip('Play recording'), findsOneWidget);
        expect(shown(), enabled);

        // A recording that cannot start says so and can be tried again.
        await tester.pumpWidget(const SizedBox());
        await settle();
        ready = Completer<void>();
        _mockAudio(tester, ready);
        await openPlayer();
        await tester.tap(button);
        await tester.pump();
        ready.completeError(PlatformException(code: 'unavailable'));
        await settle();
        expect(
          find.text('Could not play the recording. Tap play to retry.'),
          findsOneWidget,
        );
        expect(tester.widget<IconButton>(button).onPressed, isNotNull);
        expect(shown(), enabled);
        await tester.pumpWidget(const SizedBox());
        await settle();
      }
    },
  );
}
