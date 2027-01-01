import 'package:fitnep/authentication/models/privacy_preferences.dart';
import 'package:fitnep/authentication/models/privacy_policy.dart';
import 'package:fitnep/support_chat/models/support_chat_text.dart';
import 'package:fitnep/authentication/data/privacy_preferences_repository.dart';
import 'package:fitnep/authentication/providers/privacy_preferences_controller.dart';
import 'package:fitnep/authentication/screens/privacy_preferences_page.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Support Chat consent (Phase C step 1)', () {
    Finder chatOption() =>
        find.widgetWithText(SwitchListTile, SupportChatConsentText.title);
    Finder chatToggle() =>
        find.descendant(of: chatOption(), matching: find.byType(Switch));

    Future<_RecordingRepository> pumpPage(
      WidgetTester tester, {
      PrivacyPreferences initial = PrivacyPreferences.defaults,
      ThemeMode mode = ThemeMode.light,
      double textScale = 1,
    }) async {
      final repository = _RecordingRepository(initial);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            privacyPreferencesRepositoryProvider.overrideWithValue(repository),
            routeSessionProvider.overrideWith((ref) async => null),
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
            home: const PrivacyPreferencesPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return repository;
    }

    Future<void> tapChatSwitch(WidgetTester tester) async {
      await tester.ensureVisible(chatToggle());
      await tester.pumpAndSettle();
      await tester.tap(chatToggle().hitTestable());
      await tester.pumpAndSettle();
    }

    // Clients agree to exactly this text, so sharing must never start switched
    // on and the approved wording must not change unnoticed.
    testWidgets(
      "Given the Support Chat consent setting, when it loads, then it is off by default, listed first, and uses the approved wording",
      (tester) async {
        await pumpPage(tester);
        expect(tester.widget<SwitchListTile>(chatOption()).value, isFalse);
        expect(
          find.text(SupportChatConsentText.offDescription),
          findsOneWidget,
        );
        expect(find.text(SupportChatConsentText.onDescription), findsNothing);
        expect(find.text(SupportChatConsentText.explanation), findsOneWidget);
        // First switch on the page, above the existing sharing choices. The
        // list is built lazily, so collect titles top to bottom while scrolling.
        final titles = <String>[];
        final scrollable = find.byType(Scrollable).first;
        for (var step = 0; step < 20; step++) {
          final visible =
              tester
                  .widgetList<SwitchListTile>(find.byType(SwitchListTile))
                  .map(
                    (tile) => (
                      (tile.title as Text).data!,
                      tester.getTopLeft(find.byWidget(tile)).dy,
                    ),
                  )
                  .toList()
                ..sort((a, b) => a.$2.compareTo(b.$2));
          for (final (title, _) in visible) {
            if (!titles.contains(title)) titles.add(title);
          }
          final position = tester.state<ScrollableState>(scrollable).position;
          if (position.pixels >= position.maxScrollExtent) break;
          await tester.drag(scrollable, const Offset(0, -150));
          await tester.pumpAndSettle();
        }
        expect(titles, [
          'Share Support Chat',
          'Share nutrition records',
          'Share meal adherence',
          'Share meal photos',
          'Share progress photos',
          'Share device activity',
        ]);
        // The withdrawal notes: the existing one, then the approved addition.
        await tester.scrollUntilVisible(
          find.text(SupportChatConsentText.withdrawal),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text(PrivacyPolicyText.withdrawal), findsOneWidget);
        expect(find.text(SupportChatConsentText.withdrawal), findsOneWidget);
      },
    );

    // Withdrawing consent ends staff access at once, so the app asks first;
    // changing one's mind must save nothing.
    testWidgets(
      "Given Support Chat consent is on, when the user turns it off, then a confirmation asks first and Keep on changes nothing",
      (tester) async {
        final repository = await pumpPage(
          tester,
          initial: const PrivacyPreferences(shareSupportChat: true),
        );
        await tapChatSwitch(tester);
        final dialog = find.byKey(
          const ValueKey('support_chat_turn_off_dialog'),
        );
        expect(dialog, findsOneWidget);
        expect(
          find.descendant(
            of: dialog,
            matching: find.text(SupportChatConsentText.turnOffTitle),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: dialog,
            matching: find.text(SupportChatConsentText.turnOffMessage),
          ),
          findsOneWidget,
        );
        expect(find.text('Keep on'), findsOneWidget);
        expect(find.text('Turn off'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('support_chat_keep_on')));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(repository.calls, isEmpty);
        expect(tester.widget<SwitchListTile>(chatOption()).value, isTrue);
      },
    );
  });
}

class _RecordingRepository implements PrivacyPreferencesRepository {
  _RecordingRepository(this.saved);

  PrivacyPreferences saved;
  final calls = <(PrivacySharingCategory, bool)>[];

  @override
  Future<PrivacyPreferences> loadPreferences() async => saved;

  @override
  Future<PrivacyPreferences> setSharing(
    PrivacySharingCategory category,
    bool enabled,
  ) async {
    calls.add((category, enabled));
    saved = PrivacyPreferences(
      shareNutritionRecords: category == PrivacySharingCategory.nutritionRecords
          ? enabled
          : saved.shareNutritionRecords,
      shareMealAdherence: category == PrivacySharingCategory.mealAdherence
          ? enabled
          : saved.shareMealAdherence,
      shareMealPhotos: category == PrivacySharingCategory.mealPhotos
          ? enabled
          : saved.shareMealPhotos,
      shareProgressPhotos: category == PrivacySharingCategory.progressPhotos
          ? enabled
          : saved.shareProgressPhotos,
      shareActivityData: category == PrivacySharingCategory.activityData
          ? enabled
          : saved.shareActivityData,
      shareSupportChat: category == PrivacySharingCategory.supportChat
          ? enabled
          : saved.shareSupportChat,
      supportChatConsentCurrent: category == PrivacySharingCategory.supportChat
          ? enabled
          : saved.supportChatConsentCurrent,
      mealAdherenceExcludedMemberIds: saved.mealAdherenceExcludedMemberIds,
    );
    return saved;
  }
}
