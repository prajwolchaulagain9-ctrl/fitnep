import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/client/pages/client_support_chat_page.dart';
import 'package:fitnep/view/follow_up_style.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/support_chat_server.dart';
import '../support/theme_colors.dart';
import '../support/each_case.dart';

typedef _Expected = ({
  Color fill,
  Color text,
  Color accent,
  Color followUp,
  Color followUpText,
});

// Light mode as it was before the dark mode refinement of 2026-12-26.
const Map<Brightness, _Expected> _colors = {
  Brightness.light: (
    fill: Color(0xFF52613B),
    text: Color(0xFFF9FAF3),
    accent: Color(0xFF52613B),
    followUp: Color(0xFF674D9A),
    followUpText: Color(0xFFFFFFFF),
  ),
  Brightness.dark: (
    fill: Color(0xFF6FB591),
    text: Color(0xFF10261A),
    accent: Color(0xFF83C9A5),
    followUp: Color(0xFF6FB591),
    followUpText: Color(0xFF10261A),
  ),
};

Color? _fill(WidgetTester tester, Finder button) => tester
    .widget<Material>(
      find.descendant(of: button, matching: find.byType(Material)).first,
    )
    .color;

Color? _text(WidgetTester tester, String label) =>
    tester.renderObject<RenderParagraph>(find.text(label)).text.style!.color;

ThemeData _theme(Brightness brightness) =>
    brightness == Brightness.dark ? AppTheme.dark : AppTheme.light;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> pump(
    WidgetTester tester,
    ThemeData theme,
    List<Widget> buttons,
  ) => tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () {},
          label: const Text('Floating'),
        ),
        body: Column(children: buttons),
      ),
    ),
  );

  testWidgetsForEach(
    'Given the button kinds in both modes, then only filled ones have the filled-button green',
    _colors.entries,
    (tester, entry) async {
      final brightness = entry.key;
      final expected = entry.value;
      final theme = _theme(entry.key);
      late BuildContext context;
      await pump(tester, theme, [
        Builder(
          builder: (value) {
            context = value;
            return FilledButton(onPressed: () {}, child: const Text('Filled'));
          },
        ),
        ElevatedButton(onPressed: () {}, child: const Text('Elevated')),
        OutlinedButton(onPressed: () {}, child: const Text('Outlined')),
        TextButton(onPressed: () {}, child: const Text('Plain')),
        Builder(
          builder: (context) => FilledButton(
            style: destructiveButtonStyle(context),
            onPressed: () {},
            child: const Text('Remove'),
          ),
        ),
        Builder(
          builder: (context) => FilledButton(
            style: FollowUpStyle(context).action(),
            onPressed: () {},
            child: const Text('Follow up'),
          ),
        ),
      ]);
      for (final (type, label) in [
        (FilledButton, 'Filled'),
        (ElevatedButton, 'Elevated'),
        (FloatingActionButton, 'Floating'),
      ]) {
        final button = find.widgetWithText(type, label);
        expect(_fill(tester, button), expected.fill, reason: label);
        expect(_text(tester, label), expected.text, reason: label);
      }
      final followUp = find.widgetWithText(FilledButton, 'Follow up');
      expect(_fill(tester, followUp), expected.followUp);
      expect(_text(tester, 'Follow up'), expected.followUpText);

      for (final (type, label) in [
        (OutlinedButton, 'Outlined'),
        (TextButton, 'Plain'),
      ]) {
        final button = find.widgetWithText(type, label);
        expect(_fill(tester, button), Colors.transparent, reason: label);
        expect(_text(tester, label), expected.accent, reason: label);
      }
      expect(
        _fill(tester, find.widgetWithText(FilledButton, 'Remove')),
        theme.colorScheme.error,
      );

      // Text, icons and counts keep the accent, and in dark mode charts and
      // progress too; light mode has its own pastels for those.
      expect(theme.colorScheme.primary, expected.accent);
      expect(
        theme.progressIndicatorTheme.color,
        brightness == Brightness.dark
            ? expected.accent
            : const Color(0xFF3E8A5E),
      );
      expect(theme.badgeTheme.backgroundColor, expected.accent);
      expect(theme.listTileTheme.selectedColor, expected.accent);
      final brand = fitToneColors(context, FitTone.brand).foreground;
      expect(brand, expected.accent);
      if (brightness == Brightness.dark) {
        expect(fitChartAccent(context), expected.accent);
      }
    },
    setUp: () => FlutterSecureStorage.setMockInitialValues({}),
  );

  testWidgetsForEach(
    'Given a filled button in both modes, when it is pressed, focused, loading or off, then each state stays clear',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      final onSurface = theme.colorScheme.onSurface;
      var presses = 0;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pump(tester, theme, [
        FilledButton(
          focusNode: focus,
          onPressed: () => presses++,
          child: const Text('Save'),
        ),
        const FilledButton(onPressed: null, child: Text('Off')),
        FilledButton.icon(
          onPressed: null,
          icon: const FitSpinner(),
          label: const Text('Saving'),
        ),
      ]);
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.tap(save);
      expect(presses, 1);
      focus.requestFocus();
      await tester.pump(const Duration(milliseconds: 300));
      expect(focus.hasFocus, isTrue);
      expect(_fill(tester, save), expected.fill);
      expect(_text(tester, 'Save'), expected.text);

      // The tint of each state is visible, and the text on it readable.
      final overlay = theme.filledButtonTheme.style!.overlayColor!;
      final seen = {expected.fill};
      for (final state in [
        WidgetState.hovered,
        WidgetState.focused,
        WidgetState.pressed,
      ]) {
        final tint = overlay.resolve({state})!;
        expect(tint.withValues(alpha: 1), expected.text);
        final shown = Color.alphaBlend(tint, expected.fill);
        seen.add(shown);
        expect(
          contrast(expected.text, shown),
          greaterThanOrEqualTo(4.5),
          reason: '$state',
        );
      }
      expect(seen, hasLength(4));

      final off = onSurface.withValues(alpha: .12).toARGB32();
      for (final label in ['Off', 'Saving']) {
        final button = find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        );
        expect(_fill(tester, button)!.toARGB32(), off, reason: label);
        expect(
          _text(tester, label)!.toARGB32(),
          onSurface.withValues(alpha: .38).toARGB32(),
          reason: label,
        );
      }
    },
    setUp: () => FlutterSecureStorage.setMockInitialValues({}),
  );

  testWidgetsForEach(
    'Given the chat in both modes, then its round send button matches the filled buttons and still sends',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      final server = FakeSupportChatServer(
        senderId: 'asha',
        senderRole: 'client',
        senderName: 'Asha Sharma',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supportChatRepositoryProvider.overrideWithValue(server.repository),
          ],
          child: MaterialApp(
            theme: theme,
            home: const ClientSupportChatPage(clientId: 'asha'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('client_chat_input')),
        'Hello',
      );
      await tester.pumpAndSettle();
      final send = find.byKey(const Key('client_chat_send'));
      expect(_fill(tester, send), expected.fill);
      final icon = tester.element(
        find.descendant(of: send, matching: find.byType(Icon)),
      );
      expect(IconTheme.of(icon).color, expected.text);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(server.sent.single['text'], 'Hello');
    },
    setUp: () => FlutterSecureStorage.setMockInitialValues({}),
  );
}
