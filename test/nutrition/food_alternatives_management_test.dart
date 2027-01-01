import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/nutrition/models/diet_plan_day.dart';
import 'package:fitnep/nutrition/models/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/nutrition/models/exchange_list.dart';
import 'package:fitnep/nutrition/models/food_alternative_approval.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/nutrition/screens/exchange_list_details_page.dart';
import 'package:fitnep/nutrition/screens/exchange_lists_page.dart';
import 'package:fitnep/nutrition/screens/manage_food_alternatives_page.dart';
import 'package:fitnep/nutrition/widgets/approval_settings_sheet.dart';
import 'package:fitnep/nutrition/widgets/diet_plan_days_editor.dart';
import 'package:fitnep/nutrition/widgets/food_catalogue_picker.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/nutrition/providers/food_alternative_history.dart';
import 'package:fitnep/nutrition/providers/food_alternatives.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/auth_ui_capture.dart' show loadAuthCaptureFonts;
import '../support/offline_hosted_session.dart';
import 'approval_ui_fixtures.dart';

const _capture = bool.fromEnvironment('FITNEP_CAPTURE_APPROVAL_UI');
final _preview = GlobalKey();
const _previewFont = 'ApprovalPreviewDevanagari';
bool _previewFontLoaded = false;

Future<void> _loadPreviewFonts() async {
  await loadAuthCaptureFonts();
  const fallback = String.fromEnvironment('FITNEP_APPROVAL_PREVIEW_FONT');
  if (!_previewFontLoaded && fallback.isNotEmpty) {
    final font = FontLoader(_previewFont)
      ..addFont(File(fallback).readAsBytes().then(ByteData.sublistView));
    await font.load();
    _previewFontLoaded = true;
  }
}

const _save = Key('alternative_save');

Future<void> _screen(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  if (!_capture) return;
  await tester.runAsync(() async {
    final boundary =
        _preview.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final out = Directory('build/qa/food-alternatives');
    await out.create(recursive: true);
    await File('${out.path}/$name.png')
        .writeAsBytes(bytes.buffer.asUint8List());
    image.dispose();
  });
}

FitNepAccount _account() => FitNepAccount.fromJson({
  'id': ownerId,
  'full_name': 'Asha Sharma',
  'email': 'asha@example.test',
  'role': 'dietitian',
  'account_status': 'active',
  'created_at': stamp,
  'updated_at': stamp,
});

Future<void> _pump(
  WidgetTester tester,
  ApprovalUiApi api,
  Widget child, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool dark = false,
  bool reducedMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  if (_capture) await tester.runAsync(_loadPreviewFonts);
  final theme = dark ? AppTheme.dark : AppTheme.light;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        offlineHostedSessionOverride,
        authorizationRepositoryProvider.overrideWithValue(api),
        accountSessionProvider.overrideWith((_) => Stream.value(_account())),
        routeSessionProvider.overrideWith(
          (_) async => (
            uid: ownerId,
            role: FitNepRole.dietitian,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          ),
        ),
      ],
      child: RepaintBoundary(
        key: _preview,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: !_previewFontLoaded
              ? theme
              : theme.copyWith(
                  textTheme: theme.textTheme.apply(
                    fontFamilyFallback: [_previewFont],
                  ),
                ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: reducedMotion,
            ),
            child: child!,
          ),
          home: child,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  if (settle) await tester.pumpAndSettle();
}

Widget _settings({AlternativeClient? client, bool revoke = false}) => Consumer(
  builder: (context, ref, _) => Scaffold(
    body: Center(
      child: FilledButton(
        onPressed: () => showApprovalSettings(
          context,
          ref,
          change: approvalChangeFor(approval()),
          original: originalFood,
          alternative: optionFood,
          client: client,
          revoke: revoke,
        ),
        child: const Text('Open settings'),
      ),
    ),
  ),
);

void registerApprovalCatalogueFlow() {
  testWidgets(
    'Given a catalogue food, when a dietitian picks an alternative, then a directional approval is created',
    (tester) async {
      final api = ApprovalUiApi();
      await _pump(tester, api, const ExchangeListsPage());
      expect(find.text('Food Alternatives'), findsOneWidget);
      await _screen(tester, '01-my-lists-light');
      final listActions = find.byTooltip('Actions for $listName');
      await tester.scrollUntilVisible(
        listActions,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, listActions);
      await _tap(tester, find.text('Manage approval'));
      expect(find.text('Who can use this list?'), findsOneWidget);
      await _tap(tester, find.byTooltip('Close settings'));
      await _tap(tester, find.text('Approvals'));
      expect(find.text('No approval settings yet'), findsOneWidget);
      await _screen(tester, '02-approvals-empty-light');
      await _tap(tester, find.text('Add approval'));
      await _tap(tester, find.text(originalName));
      expect(
        find.text(originalName),
        findsNothing,
        reason: 'A food cannot be its own alternative',
      );
      await _tap(tester, find.text(optionName));
      expect(find.text('All assigned clients'), findsOneWidget);
      await _screen(tester, '03-approval-settings-light');
      await _tap(tester, find.byKey(_save));
      expect(api.writes.single.data, containsPair('revision', 0));
      expect(
        api.writes.single.data,
        containsPair('original_food_id', originalId),
      );
      expect(
        api.writes.single.data,
        containsPair('alternative_food_id', optionId),
      );
      expect(find.textContaining('1 direct approval'), findsOneWidget);
      await _screen(tester, '04-approvals-light');
    },
  );
}

void main() {
  registerApprovalCatalogueFlow();

  testWidgets(
    'Given default client audiences, when the directory is paged and the keyboard opens, then selections and layout remain usable',
    (tester) async {
      final api = ApprovalUiApi();
      await _pump(
        tester,
        api,
        _settings(client: clientA),
        dark: true,
        scale: 1.3,
        size: const Size(360, 800),
      );
      await _tap(tester, find.text('Open settings'));
      expect(find.text('1 of 100 selected'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RadioGroup<FoodAlternativeAudienceMode> &&
              widget.groupValue == FoodAlternativeAudienceMode.selectedOnly,
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text('Load more clients'));
      await _tap(tester, find.text(clientB.name));
      expect(find.text('2 of 100 selected'), findsOneWidget);
      final search = find.widgetWithText(TextField, 'Search assigned clients');
      await tester.ensureVisible(search);
      await tester.enterText(search, 'Prakriti');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text(clientB.name), findsNothing);
      expect(find.text('2 of 100 selected'), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 284);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await _screen(tester, '05-client-selection-dark-keyboard');
      await _tap(tester, find.byKey(_save));
      expect(api.writes.single.data['audience_client_ids'], [
        clientA.id,
        clientB.id,
      ]);
      expect(api.writes.single.data['audience_mode'], 'selected_only');
    },
  );

  testWidgets(
    'Given an approval conflict, when a dietitian retries, then the note remains and review is required',
    (tester) async {
      final api = ApprovalUiApi(records: [approval()]);
      api.nextWriteFailure = approvalFailure(409, 'approval-changed');
      api.beforeWriteFailure = () => api.records[0] = approval(
        revision: 2,
        audience: restrictedAudience(),
      );
      await _pump(tester, api, _settings());
      await _tap(tester, find.text('Open settings'));
      await _tap(tester, find.text('All except selected clients'));
      await _tap(tester, find.text(clientA.name));
      await _tap(tester, find.text('Add a private note'));
      final note = find.byType(TextFormField).last;
      await tester.ensureVisible(note);
      await tester.enterText(note, 'Preserve this note');
      await _tap(tester, find.byKey(_save));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Save changes'),
        ),
      );
      expect(api.writes.length, 1);
      expect(tester.widget<FilledButton>(find.byKey(_save)).onPressed, isNull);
      await _screen(tester, '06-conflict-light');
      await _tap(tester, find.text('Review latest settings'));
      expect(find.text('Preserve this note'), findsOneWidget);
      expect(find.text('1 of 100 selected'), findsOneWidget);
      await _tap(tester, find.text('All assigned clients'));
      await _tap(tester, find.byKey(_save));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Save changes'),
        ),
      );
      expect(api.writes.map((call) => call.data['revision']), [1, 2]);
      expect(api.writes.last.data['reason'], 'Preserve this note');
      expect(api.writes.last.data['audience_mode'], 'all_clients');
    },
  );

  testWidgets(
    'Given a pending save, when the button is tapped again, then it stays stable and ignores duplicate taps',
    (tester) async {
      final api = ApprovalUiApi()..holdWrite = Completer<void>();
      await _pump(tester, api, _settings());
      await _tap(tester, find.text('Open settings'));
      final size = tester.getSize(find.byKey(_save));
      await _tap(tester, find.byKey(_save), settle: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getSize(find.byKey(_save)), size);
      expect(tester.widget<FilledButton>(find.byKey(_save)).onPressed, isNull);
      await tester.tap(find.byKey(_save));
      expect(api.writes.length, 1);
      await _screen(tester, '07-saving-light');
      api.holdWrite!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Approval saved.'), findsOneWidget);
    },
  );

  testWidgets(
    'Given an exchange list, when approval is requested, then confirmation is required and archived approvals can be revoked',
    (tester) async {
      final api = ApprovalUiApi();
      await _pump(
        tester,
        api,
        ExchangeListDetailsPage(list: activeExchangeList),
        size: const Size(430, 900),
      );
      expect(find.text('Planning only'), findsOneWidget);
      await _screen(tester, '08-exchange-details-light');
      await _tap(tester, find.text('Manage approval'));
      await _tap(tester, find.byKey(_save));
      expect(find.text('Approve exchange list?'), findsOneWidget);
      await _screen(tester, '09-exchange-confirmation-light');
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Approve exchange list'),
        ),
      );
      expect(api.writes.single.data['exchange_list_id'], listId);
      expect(find.text('Approved · All clients'), findsOneWidget);

      api.records[0] = approval(
        kind: FoodAlternativeApprovalKind.exchangeListApproval,
        archived: true,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(
        tester,
        api,
        ExchangeListDetailsPage(
          list: ExchangeList.fromJson(exchangeJson(archived: true)),
        ),
      );
      expect(find.text('Manage approval'), findsNothing);
      expect(
        find.text('Archived lists cannot grant swap approval.'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Revoke approval'));
      await _tap(tester, find.byKey(_save));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Revoke approval'),
        ),
      );
      expect(api.writes.last.data['status'], 'revoked');
    },
  );

  testWidgets(
    'Given a server preview, when a dietitian manages exclusions, then revoked records appear and the exclusion targets one client',
    (tester) async {
      final api = ApprovalUiApi(
        records: [
          approval(),
          approval(kind: FoodAlternativeApprovalKind.exchangeListApproval),
        ],
      );
      await _pump(
        tester,
        api,
        const ManageFoodAlternativesPage(foodId: originalId, client: clientA),
        dark: true,
      );
      expect(
        find.textContaining('Outside the approval audience'),
        findsOneWidget,
      );
      expect(find.text('Approved for this client'), findsNothing);
      await _screen(tester, '10-manage-preview-dark');
      await _tap(tester, find.byTooltip('Actions for $optionName'));
      await _tap(tester, find.text('Exclude for this client'));
      await _tap(tester, find.text('For this original food'));
      await _tap(
        tester,
        find.text('For this food within an exchange list').last,
      );
      await _tap(tester, find.text('Exchange list'));
      await _tap(tester, find.text(listName).last);
      await _screen(tester, '11-client-exclusion-dark');
      await _tap(tester, find.byKey(_save));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Exclude for this client'),
        ),
      );
      final data = api.writes.single.data;
      expect(data['client_id'], clientA.id);
      expect(data['original_food_id'], originalId);
      expect(data['exchange_list_id'], listId);

      final revoked = ApprovalUiApi(records: [approval(revoked: true)]);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(
        tester,
        revoked,
        const ManageFoodAlternativesPage(foodId: originalId),
      );
      expect(find.text(optionName), findsNothing);
      await _tap(
        tester,
        find.text('Previous approvals and unavailable settings'),
      );
      expect(find.text(optionName), findsOneWidget);
      expect(find.text('Revoked'), findsOneWidget);
    },
  );

  testWidgets(
    'Given sparse history, when a client context is denied, then scanning continues without that context',
    (tester) async {
      final api = ApprovalUiApi();
      api.historyResponse = (request) async {
        if (request.query['client_id'] == null) {
          return {
            'entries': [generalEvent()],
            'next_cursor': null,
          };
        }
        return request.query['after'] == null
            ? {'entries': <Object>[], 'next_cursor': 'page-two'}
            : {
                'entries': [personalEvent()],
                'next_cursor': 'page-three',
              };
      };
      await _pump(
        tester,
        api,
        const ExchangeListsPage(
          destination: (
            tab: AlternativeTab.history,
            client: clientA,
            filters: emptyApprovalHistoryFilters,
          ),
        ),
      );
      expect(find.text('No client history available'), findsNothing);
      expect(
        find.text('No matches on this page. More history is available.'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Load more history'));
      expect(
        find.text('Client removed from selected audience'),
        findsOneWidget,
      );
      await _screen(tester, '12-client-history-light');
      await _tap(tester, find.text('Client removed from selected audience'));
      expect(find.text('Private note'), findsNothing);
      expect(find.textContaining('Client explicitly included'), findsOneWidget);
      expect(
        find.textContaining('Client not individually selected'),
        findsOneWidget,
      );
      await _screen(tester, '13-history-details-light');
      Navigator.of(tester.element(find.text('Previous configuration'))).pop();
      await tester.pumpAndSettle();
      api.deniedClient = clientA.id;
      await _tap(tester, find.text('Load more history'));
      expect(find.text(clientA.name), findsNothing);
      expect(find.text('Client removed from selected audience'), findsNothing);
      expect(find.text('General settings'), findsOneWidget);
      expect(find.text('Alternative audience updated'), findsOneWidget);
      await _tap(tester, find.text('Alternative audience updated'));
      expect(find.text('General configuration note'), findsOneWidget);
      expect(find.text('Active · 1 selected client'), findsOneWidget);
      expect(find.text('Active · All except 2 clients'), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'Sep 22, 2026 ·')),
        findsOneWidget,
        reason: 'UTC activity is dated September 22 in Nepal',
      );
    },
  );

  testWidgets(
    'Given food, list and event filters, when history is searched and reset, then stable identifiers are submitted and cleared',
    (tester) async {
      final api = ApprovalUiApi();
      await _pump(
        tester,
        api,
        const ExchangeListsPage(
          destination: (
            tab: AlternativeTab.history,
            client: clientA,
            filters: emptyApprovalHistoryFilters,
          ),
        ),
        dark: true,
        size: const Size(768, 920),
        scale: 1.5,
      );
      await _tap(tester, find.text('Include general changes'));
      expect(api.calls.last.query['include_general_changes'], 'true');
      await _tap(tester, find.text('Filters'));
      await _tap(tester, find.text('Choose food'));
      await _tap(tester, find.text(optionName));
      await _tap(tester, find.text('Any exchange list'));
      await _tap(tester, find.text(listName).last);
      await _tap(tester, find.text('Any event'));
      await _tap(tester, find.text('Audience changed').last);
      await _screen(tester, '14-history-filters-dark-tablet');
      await _tap(tester, find.text('Apply filters'));
      final call = api.calls.lastWhere(
        (call) => call.path.endsWith('/client-history'),
      );
      expect(call.query['food_id'], optionId);
      expect(call.query['exchange_list_id'], listId);
      expect(call.query['event_type'], 'audience_changed');
      expect(call.query.containsKey('after'), isFalse);
      await _tap(tester, find.text('Filters applied'));
      await _tap(tester, find.text('Reset'));
      await _tap(tester, find.text('Apply filters'));
      expect(find.text('Filters'), findsOneWidget);
    },
  );

  testWidgets(
    'Given a meal draft, when catalogue navigation returns, then the draft and search remain',
    (tester) async {
      final api = ApprovalUiApi();
      final daysKey = GlobalKey<DietPlanDaysEditorState>();
      await _pump(
        tester,
        api,
        Scaffold(
          body: Builder(
            builder: (context) => DietPlanDaysEditor(
              key: daysKey,
              initialDays: const [
                DietPlanDay(
                  meals: [
                    DietPlanMeal(
                      title: 'Draft breakfast',
                      foods: [
                        DietPlanFood(
                          foodId: originalId,
                          name: originalName,
                          unit: 'g',
                          amount: 130,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
              onManageAlternatives: (food) => openFoodAlternativeManagement(
                context,
                foodId: food.id,
                food: food,
                client: clientA,
              ),
            ),
          ),
        ),
      );
      final before = daysKey.currentState!.days
          .map((day) => day.toJson())
          .toList();
      await _tap(tester, find.text('Add food'));
      final field = find.widgetWithText(TextField, 'Search foods');
      await tester.enterText(field, 'brown');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Actions for $optionName'));
      await _tap(tester, find.text('Manage alternatives'));
      expect(find.byType(ManageFoodAlternativesPage), findsOneWidget);
      expect(find.text(clientA.name), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('brown'), findsOneWidget);
      expect(find.byType(FoodCataloguePicker), findsOneWidget);
      await _tap(tester, find.byTooltip('Close catalogue'));
      expect(daysKey.currentState!.days.map((day) => day.toJson()), before);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets(
    'Given a blocked directional pair, when the block is removed, then no approval is granted',
    (tester) async {
      final api = ApprovalUiApi(records: [approval()]);
      await _pump(
        tester,
        api,
        const ManageFoodAlternativesPage(foodId: originalId),
      );
      await _tap(tester, find.byTooltip('Actions for $optionName'));
      await _tap(tester, find.text('Block alternative'));
      await _tap(tester, find.byKey(_save));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Block alternative'),
        ),
      );
      expect(api.writes.single.data['kind'], 'food_pair_exclusion');
      expect(find.text('Blocked alternatives'), findsOneWidget);
      await _tap(tester, find.byTooltip('Actions for $optionName'));
      await _tap(tester, find.text('Remove block'));
      await _tap(tester, find.byKey(_save));
      expect(
        find.textContaining(
          'It does not create a new approval.',
          findRichText: true,
        ),
        findsWidgets,
      );
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Remove block'),
        ),
      );
      expect(api.writes.last.data['revision'], 1);
      expect(api.writes.last.data['status'], 'revoked');
      expect(
        api.records
            .where((row) => row.relationship.kind.supportsAudience)
            .single
            .revision,
        1,
      );
    },
  );

  testWidgets(
    'Given a failed approval history read, when the user retries, then loading progress appears and history recovers',
    (tester) async {
      final api = ApprovalUiApi();
      api.historyResponse = (_) async => throw approvalFailure(503);
      await _pump(
        tester,
        api,
        const ExchangeListsPage(
          destination: (
            tab: AlternativeTab.history,
            client: null,
            filters: emptyApprovalHistoryFilters,
          ),
        ),
      );
      expect(find.text('History unavailable'), findsOneWidget);
      expect(find.text('Sensitive server error for test'), findsNothing);
      await _screen(tester, '17-history-error-light');
      final page = Completer<Map<String, dynamic>>();
      api.historyResponse = (_) => page.future;
      await _tap(tester, find.text('Try again'), settle: false);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Loading approval history…'), findsOneWidget);
      await _screen(tester, '18-history-loading-light');
      page.complete({
        'entries': [generalEvent()],
        'next_cursor': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('Alternative audience updated'), findsOneWidget);
    },
  );

  testWidgets(
    'Given food history, when the shared route opens and Back is pressed, then management returns',
    (tester) async {
      final api = ApprovalUiApi(records: [approval()]);
      final router = GoRouter(
        initialLocation: AppRoutes.dietitianExchangeLists,
        routes: [
          GoRoute(
            path: AppRoutes.dietitianExchangeLists,
            builder: (_, state) => ExchangeListsPage(
              destination:
                  state.extra as AlternativeDestination? ??
                  (
                    tab: AlternativeTab.approvals,
                    client: clientA,
                    filters: emptyApprovalHistoryFilters,
                  ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await _pump(
        tester,
        api,
        MaterialApp.router(routerConfig: router, theme: AppTheme.light),
      );
      await _tap(tester, find.text(originalName));
      expect(find.byType(ManageFoodAlternativesPage), findsOneWidget);
      await _tap(tester, find.text('View history'));
      expect(find.text('Include general changes'), findsOneWidget);
      final request = api.calls.lastWhere(
        (call) => call.path.endsWith('/client-history'),
      );
      expect(request.query['client_id'], clientA.id);
      expect(request.query['food_id'], originalId);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ManageFoodAlternativesPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Add approval'), findsOneWidget);
      expect(find.text(clientA.name), findsOneWidget);
    },
  );

  for (final layout in [
    (width: 320.0, scale: 2.0, dark: true),
    (width: 360.0, scale: 1.5, dark: false),
    (width: 430.0, scale: 1.3, dark: true),
  ]) {
    testWidgets(
      'Given a width of ${layout.width} with ${layout.scale} text, when motion is reduced, then the section fits',
      (tester) async {
        final api = ApprovalUiApi(records: [approval()]);
        await _pump(
          tester,
          api,
          const ExchangeListsPage(),
          size: Size(layout.width, 700),
          scale: layout.scale,
          dark: layout.dark,
          reducedMotion: true,
        );
        expect(find.text('My Lists'), findsOneWidget);
        await _tap(tester, find.text('Approvals'));
        expect(find.text('Add approval'), findsOneWidget);
        await _screen(tester, '15-width-${layout.width.toInt()}-approvals');
        await _tap(tester, find.text('History'));
        await _screen(tester, '16-width-${layout.width.toInt()}-history');
      },
    );
  }
}
