import 'dart:async';

import 'package:fitnep/model/authentication/privacy_preferences.dart';
import 'package:fitnep/model/shared/privacy_policy.dart';
import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/repo/authentication/privacy_preferences_repository.dart';
import 'package:fitnep/viewmodel/authentication/privacy_preferences_controller.dart';
import 'package:fitnep/view/authentication/pages/privacy_preferences_page.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    "Given a withdrawal response is lost, when consent reloads, then the current consent is loaded again",
    (tester) async {
      final repository = _LostResponseRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            privacyPreferencesRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: PrivacyPreferencesPage()),
        ),
      );
      await tester.pumpAndSettle();

      final option = find.widgetWithText(
        SwitchListTile,
        'Share progress photos',
      );
      final toggle = find.descendant(of: option, matching: find.byType(Switch));
      // The list is built lazily; scroll the row into view before using it.
      await tester.scrollUntilVisible(
        option,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(option).value, isTrue);
      await tester.tap(toggle.hitTestable());
      await tester.pump();
      await tester.pump();
      expect(option, findsOneWidget);
      expect(tester.widget<SwitchListTile>(option).onChanged, isNull);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      repository.reload.complete(repository.saved);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(option).value, isFalse);
      expect(tester.widget<SwitchListTile>(option).onChanged, isNotNull);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'Given activity sharing, when it is shown and turned on, then it names who can see it, that earlier days are included and that turning it off deletes nothing',
    (tester) async {
      tester.view.physicalSize = const Size(400, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repository = _RecordingRepository(PrivacyPreferences.defaults);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            privacyPreferencesRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: PrivacyPreferencesPage()),
        ),
      );
      await tester.pumpAndSettle();
      final option = find.widgetWithText(
        SwitchListTile,
        'Share device activity',
      );
      Finder says(String text) =>
          find.descendant(of: option, matching: find.text(text));
      expect(says(activityPrivateDescription), findsOneWidget);
      expect(find.text(PrivacyPolicyText.activitySharing), findsOneWidget);
      expect(find.text(PrivacyPolicyText.withdrawal), findsOneWidget);
      await tester.tap(
        find.descendant(of: option, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(says(activitySharedDescription), findsOneWidget);
      expect(repository.calls, [(PrivacySharingCategory.activityData, true)]);
      expect(repository.saved.shareNutritionRecords, isFalse);
    },
  );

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

    testWidgets(
      "Given Support Chat consent is off, when the user turns it on, then only share_support_chat is sent and no dialog appears",
      (tester) async {
        final repository = await pumpPage(
          tester,
          initial: const PrivacyPreferences(
            shareMealPhotos: true,
            shareNutritionRecords: true,
          ),
        );
        await tapChatSwitch(tester);
        expect(
          find.byKey(const ValueKey('support_chat_turn_off_dialog')),
          findsNothing,
        );
        expect(repository.calls, [(PrivacySharingCategory.supportChat, true)]);
        expect(tester.widget<SwitchListTile>(chatOption()).value, isTrue);
        expect(find.text(SupportChatConsentText.onDescription), findsOneWidget);
        // The other choices are unchanged.
        expect(
          repository.saved,
          const PrivacyPreferences(
            shareMealPhotos: true,
            shareNutritionRecords: true,
            shareSupportChat: true,
            supportChatConsentCurrent: true,
          ),
        );
        expect(
          tester
              .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, 'Share meal photos'),
              )
              .value,
          isTrue,
        );
      },
    );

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

    testWidgets(
      "Given the turn-off confirmation, when the user chooses Turn off, then one change is sent and the rest are kept",
      (tester) async {
        final repository = await pumpPage(
          tester,
          initial: const PrivacyPreferences(
            shareSupportChat: true,
            shareMealPhotos: true,
          ),
        );
        await tapChatSwitch(tester);
        await tester.tap(find.byKey(const ValueKey('support_chat_turn_off')));
        await tester.pumpAndSettle();
        expect(repository.calls, [(PrivacySharingCategory.supportChat, false)]);
        expect(
          repository.saved,
          const PrivacyPreferences(shareMealPhotos: true),
        );
        expect(tester.widget<SwitchListTile>(chatOption()).value, isFalse);
        expect(
          find.text(SupportChatConsentText.offDescription),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given the turn-off confirmation, when the user taps outside it, then the dialog closes without changing consent",
      (tester) async {
        final repository = await pumpPage(
          tester,
          initial: const PrivacyPreferences(shareSupportChat: true),
        );
        final dialog = find.byKey(
          const ValueKey('support_chat_turn_off_dialog'),
        );
        await tapChatSwitch(tester);
        expect(dialog, findsOneWidget);
        // The barrier covers the page, so a tap on the switch behind it
        // reaches the barrier: the dialog closes, nothing is sent, the
        // consent stays on and no second dialog opens.
        await tester.tap(chatToggle(), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(repository.calls, isEmpty);
        expect(repository.saved.shareSupportChat, isTrue);
        expect(tester.widget<SwitchListTile>(chatOption()).value, isTrue);
        expect(find.text(SupportChatConsentText.onDescription), findsOneWidget);

        // The same applies to a tap anywhere outside the dialog.
        await tapChatSwitch(tester);
        expect(dialog, findsOneWidget);
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(repository.calls, isEmpty);
        expect(tester.widget<SwitchListTile>(chatOption()).value, isTrue);

        // After dismissal the switch opens exactly one dialog again, and
        // confirming sends exactly one withdrawal.
        await tapChatSwitch(tester);
        expect(dialog, findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('support_chat_turn_off')));
        await tester.pumpAndSettle();
        expect(repository.calls, [(PrivacySharingCategory.supportChat, false)]);
      },
    );

    testWidgets(
      "Given sharing was turned on under the earlier wording, when the page opens, then the client is asked to agree again",
      (tester) async {
        final repository = await pumpPage(
          tester,
          initial: const PrivacyPreferences(shareSupportChat: true),
        );
        final notice = find.byKey(
          const ValueKey('support_chat_consent_update'),
        );
        expect(notice, findsOneWidget);
        expect(find.text(SupportChatConsentText.updateMessage), findsOneWidget);
        expect(repository.calls, isEmpty);

        final agree = find.byKey(const ValueKey('support_chat_consent_agree'));
        await tester.ensureVisible(agree);
        await tester.pumpAndSettle();
        await tester.tap(agree);
        await tester.pumpAndSettle();
        expect(repository.calls, [(PrivacySharingCategory.supportChat, true)]);
        expect(notice, findsNothing);
        expect(tester.widget<SwitchListTile>(chatOption()).value, isTrue);

        // Withdrawing and turning it on again never needs a second question.
        await tapChatSwitch(tester);
        await tester.tap(find.byKey(const ValueKey('support_chat_turn_off')));
        await tester.pumpAndSettle();
        expect(notice, findsNothing);
      },
    );

    test('the consent wording names who sees what', () {
      const text = SupportChatConsentText.explanation;
      for (final fact in [
        'your assigned dietitian',
        'the reason written by support staff',
        'the messages support staff select',
        'replies you send directly to your dietitian',
        'staff messages, photos or files',
        'We notify you each time',
        'FitNep admins do not read your chat',
      ]) {
        expect(text, contains(fact));
      }
      expect(text, isNot(contains('dietitian and FitNep admins do not read')));
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given the privacy preferences page at 320 px and 2x text in ${mode.name} mode, when it opens, then it fits the screen",
        (tester) async {
          tester.view.physicalSize = const Size(320, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await pumpPage(
            tester,
            initial: const PrivacyPreferences(shareSupportChat: true),
            mode: mode,
            textScale: 2,
          );
          expect(tester.takeException(), isNull);
          // At 2x text the header fills the screen; scroll to the card first.
          await tester.scrollUntilVisible(
            chatOption(),
            100,
            scrollable: find.byType(Scrollable).first,
          );
          expect(tester.takeException(), isNull);
          expect(
            Theme.of(tester.element(chatOption())).brightness,
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          );
          for (final text in [
            SupportChatConsentText.onDescription,
            SupportChatConsentText.explanation,
            SupportChatConsentText.withdrawal,
          ]) {
            await tester.scrollUntilVisible(
              find.text(text),
              100,
              maxScrolls: 200,
              scrollable: find.byType(Scrollable).first,
            );
            expect(tester.takeException(), isNull);
          }
          // The confirmation dialog fits too.
          await tester.scrollUntilVisible(
            chatToggle(),
            -100,
            maxScrolls: 200,
            scrollable: find.byType(Scrollable).first,
          );
          await tapChatSwitch(tester);
          expect(tester.takeException(), isNull);
          expect(
            find.text(SupportChatConsentText.turnOffMessage),
            findsOneWidget,
          );
        },
      );
    }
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

class _LostResponseRepository implements PrivacyPreferencesRepository {
  var saved = const PrivacyPreferences(shareProgressPhotos: true);
  final reload = Completer<PrivacyPreferences>();
  var initialLoad = true;

  @override
  Future<PrivacyPreferences> loadPreferences() async {
    if (!initialLoad) return reload.future;
    initialLoad = false;
    return saved;
  }

  @override
  Future<PrivacyPreferences> setSharing(
    PrivacySharingCategory category,
    bool enabled,
  ) async {
    expect(category, PrivacySharingCategory.progressPhotos);
    saved = PrivacyPreferences(shareProgressPhotos: enabled);
    throw TimeoutException('Save response lost');
  }
}
