import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/meal_adherence_provider.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// 10:00 in Nepal on 2026-12-18: the last seven days are Dec 12 to 18.
final _now = DateTime.parse('2026-12-18T04:15:00Z');

const _weightPath = 'clients/client/weight-history';
const _adherencePath = 'clients/client/meal-adherence';

AuthorizationRequestFailure _failure(int status) => AuthorizationRequestFailure(
  status == 403
      ? 'You do not have permission to access this feature.'
      : 'The server is temporarily unavailable.',
  host: 'api.test',
  type: DioExceptionType.badResponse,
  statusCode: status,
);

/// Answers the assigned-client page. Only the two progress reads return
/// data; every other client request is refused, as for a viewer without
/// those permissions, so the page shows its own refusal states.
class _ProgressApi extends Fake implements AuthorizationRepository {
  _ProgressApi({
    List<Map<String, dynamic>>? weights,
    this.adherence = _weekWithPlan,
    this.weightFailures = const [],
    this.adherenceFailures = const [],
  }) : weights = weights ?? [_weight(1, 70.2), _weight(4, 70.9)];

  final List<Map<String, dynamic>> weights;
  final Map<String, dynamic> Function(String from, String to) adherence;

  /// Status codes of the failures to return, in order, before succeeding.
  final List<int> weightFailures;
  final List<int> adherenceFailures;

  final calls = <String>[];
  int weightReads = 0;
  int adherenceReads = 0;
  Completer<void>? hold;

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    calls.add('GET $path');
    if (path == _weightPath) {
      final attempt = weightReads++;
      await hold?.future;
      if (attempt < weightFailures.length) {
        throw _failure(weightFailures[attempt]);
      }
      expect(key, 'records');
      return weights;
    }
    if (path == 'clients/client/diet-plans') return const [];
    throw _failure(403);
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    calls.add('$method $path');
    if (path == _adherencePath) {
      expect(method, 'GET');
      expect(query, {'from': '2026-12-12', 'to': '2026-12-18'});
      final attempt = adherenceReads++;
      await hold?.future;
      if (attempt < adherenceFailures.length) {
        throw _failure(adherenceFailures[attempt]);
      }
      return adherence(query!['from'] as String, query['to'] as String);
    }
    throw _failure(403);
  }
}

/// Weight periods are relative to the device's clock, as on the client's
/// own Wellness page, so weights are dated from it too.
DateTime _weighedAt(int daysAgo) =>
    DateTime.now().toUtc().subtract(Duration(days: daysAgo));

Map<String, dynamic> _weight(int daysAgo, double kg) => {
  'id': 'w$daysAgo',
  'recorded_at': _weighedAt(daysAgo).toIso8601String(),
  'details': {'weight_kg': kg},
};

String _nepalDay(int daysAgo) =>
    _weighedAt(daysAgo)
        .add(const Duration(hours: 5, minutes: 45))
        .toIso8601String()
        .substring(0, 10);

/// Scrolls [target] fully into view (not under the app bar), then taps it.
Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Map<String, dynamic> _noPlanDay(String date, String today) => {
  'date': date,
  'has_plan': false,
  'in_progress': date == today,
  'planned': 0,
  'logged': 0,
  'skipped': 0,
  'not_recorded': 0,
  'upcoming': 0,
  'adherence_percent': null,
};

Map<String, dynamic> _planDay(
  String date, {
  required int planned,
  int logged = 0,
  int skipped = 0,
  int upcoming = 0,
  int? percent,
  bool today = false,
}) => {
  'date': date,
  'has_plan': true,
  'in_progress': today,
  'planned': planned,
  'logged': logged,
  'skipped': skipped,
  'not_recorded': planned - logged - skipped - upcoming,
  'upcoming': upcoming,
  'adherence_percent': percent,
};

Map<String, dynamic> _response(
  String from,
  String to, [
  Map<String, Map<String, dynamic>> days = const {},
]) {
  final dates = [
    for (
      var day = DateTime.parse('${from}T00:00:00Z');
      !day.isAfter(DateTime.parse('${to}T00:00:00Z'));
      day = day.add(const Duration(days: 1))
    )
      day.toIso8601String().substring(0, 10),
  ];
  return {
    'from': from,
    'to': to,
    'today': to,
    'time_zone': 'Asia/Kathmandu',
    'days': [for (final date in dates) days[date] ?? _noPlanDay(date, to)],
  };
}

/// Today 1 logged, 1 not recorded, 1 upcoming (50% so far); two past days
/// with plans, the rest without.
Map<String, dynamic> _weekWithPlan(String from, String to) =>
    _response(from, to, {
      '2026-12-18': _planDay(
        '2026-12-18',
        planned: 3,
        logged: 1,
        upcoming: 1,
        percent: 50,
        today: true,
      ),
      '2026-12-17': _planDay(
        '2026-12-17',
        planned: 3,
        logged: 2,
        skipped: 1,
        percent: 67,
      ),
      '2026-12-16': _planDay('2026-12-16', planned: 2, percent: 0),
    });

Future<void> _pump(
  WidgetTester tester,
  _ProgressApi api, {
  FitNepRole role = FitNepRole.dietitian,
  bool plansOnly = false,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(api),
        mealAdherenceClockProvider.overrideWithValue(() => _now),
        routeSessionProvider.overrideWith(
          (_) async => (
            uid: role.name,
            role: role,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          ),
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
        home: ClientRecordsPage(clientId: 'client', plansOnly: plansOnly),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (role != FitNepRole.dietitian || plansOnly) return;
  await _tap(tester, find.byTooltip('Show records'));
  await _tap(tester, find.byType(DropdownButtonFormField<String>));
  await tester.tap(find.text('Progress summary').last);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }
}

final _section = find.byKey(const Key('client_progress_section'));
final _weightCard = find.byKey(const Key('client_progress_weight'));
final _adherenceCard = find.byKey(const Key('client_progress_adherence'));
final _chart = find.byKey(const Key('client_progress_weight_chart'));

Future<void> _show(
  WidgetTester tester,
  Finder target, {
  bool settle = true,
}) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Finder _inSection(Finder matching) =>
    find.descendant(of: _section, matching: matching);

List<String> _chartDates(WidgetTester tester) => [
  for (final point in tester.widget<TrendLineChart>(_chart).points)
    point.date!.toIso8601String().substring(0, 10),
];

void main() {
  testWidgets(
    "Given an assigned dietitian, when client progress opens, then weight and adherence are shown as read-only",
    (tester) async {
      final api = _ProgressApi();
      await _pump(tester, api);
      await _show(tester, _chart);
      expect(find.text('Progress'), findsOneWidget);
      expect(find.text('Weight trend'), findsOneWidget);
      expect(
        find.textContaining('Latest recorded weight: 70.2 kg'),
        findsOneWidget,
      );
      expect(_chartDates(tester), [_nepalDay(4), _nepalDay(1)]);

      await _show(tester, find.text('So far today'));
      expect(find.text('In progress'), findsOneWidget);
      expect(_inSection(find.text('50%')), findsOneWidget);
      expect(_inSection(find.text('Upcoming 1')), findsOneWidget);
      expect(
        find.text('1 meal is not due yet and is not counted.'),
        findsOneWidget,
      );
      await _show(tester, find.text('67%'));
      expect(_inSection(find.text('0%')), findsOneWidget);
      expect(_inSection(find.text('No plan')), findsNWidgets(4));
      expect(_inSection(find.text('Upcoming 0')), findsNothing);

      // Read-only: no field, switch, menu or save action in the section;
      // the only buttons are the chart's period chips.
      for (final type in [
        TextField,
        Checkbox,
        Switch,
        PopupMenuButton,
        FilledButton,
        ElevatedButton,
        OutlinedButton,
        IconButton,
      ]) {
        expect(_inSection(find.byType(type)), findsNothing, reason: '$type');
      }
      expect(_inSection(find.byType(ChoiceChip)), findsNWidgets(3));
      // Only reads were sent, once each, and only for this client.
      expect(api.calls.where((call) => !call.startsWith('GET ')), isEmpty);
      expect(api.weightReads, 1);
      expect(api.adherenceReads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final role in [FitNepRole.admin, FitNepRole.client, FitNepRole.staff]) {
    testWidgets(
      "Given the ${role.name} role, when the client page opens, then no Progress section appears and no progress reads run",
      (tester) async {
        final api = _ProgressApi();
        await _pump(tester, api, role: role);
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -4000),
        );
        await tester.pumpAndSettle();
        expect(_section, findsNothing);
        expect(api.weightReads, 0);
        expect(api.adherenceReads, 0);
      },
    );
  }

  testWidgets(
    "Given the plans-only page, when it opens, then it has no Progress section",
    (tester) async {
      final api = _ProgressApi();
      await _pump(tester, api, plansOnly: true);
      expect(_section, findsNothing);
      expect(api.weightReads + api.adherenceReads, 0);
    },
  );

  testWidgets(
    "Given the server refuses a progress request, when the refusal is shown, then it explains sharing and care-team access",
    (tester) async {
      // The server refuses (403) when sharing is off, privacy acceptance is
      // missing, the viewer is not or no longer assigned, or is an admin.
      final api = _ProgressApi(weightFailures: [403], adherenceFailures: [403]);
      await _pump(tester, api);
      await _show(tester, _adherenceCard);
      expect(
        find.textContaining('The client is not sharing nutrition records'),
        findsOneWidget,
      );
      expect(
        find.textContaining('The client is not sharing meal adherence'),
        findsOneWidget,
      );
      expect(_chart, findsNothing);
      expect(find.text('So far today'), findsNothing);
      expect(_inSection(find.textContaining('%')), findsNothing);
      expect(_inSection(find.textContaining('kg')), findsNothing);
    },
  );

  testWidgets(
    "Given the progress section loads and then fails, when each error is shown, then each can be retried",
    (tester) async {
      final api = _ProgressApi(weightFailures: [503], adherenceFailures: [401])
        ..hold = Completer<void>();
      await _pump(tester, api, settle: false);
      await tester.pump();
      await _show(tester, _adherenceCard, settle: false);
      expect(
        _inSection(find.byType(CircularProgressIndicator)),
        findsNWidgets(2),
      );
      expect(_inSection(find.textContaining('%')), findsNothing);

      api.hold!.complete();
      await tester.pumpAndSettle();
      await _show(tester, _adherenceCard);
      // Not a refusal of sharing: a deactivated session (401) or an outage.
      expect(find.text('Weight history could not be loaded.'), findsOneWidget);
      expect(find.text('Meal adherence could not be loaded.'), findsOneWidget);

      await _tap(
        tester,
        find.byKey(const Key('client_progress_adherence_retry')),
      );
      expect(api.adherenceReads, 2);
      expect(api.weightReads, 1, reason: 'each card retries only itself');
      await _show(tester, find.text('So far today'));
      expect(find.text('Meal adherence could not be loaded.'), findsNothing);

      final weightRetry = find.byKey(const Key('client_progress_weight_retry'));
      await tester.scrollUntilVisible(
        weightRetry,
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, weightRetry);
      expect(api.weightReads, 2);
      await _show(tester, _chart);
      expect(_chartDates(tester), hasLength(2));
    },
  );

  testWidgets(
    "Given an unexpected adherence response, when progress loads, then the error is shown",
    (tester) async {
      final api = _ProgressApi(
        adherence: (from, to) {
          final response = _weekWithPlan(from, to);
          ((response['days'] as List)[6] as Map)['logged'] = 9;
          return response;
        },
      );
      await _pump(tester, api);
      await _show(tester, _adherenceCard);
      expect(find.text('Meal adherence could not be loaded.'), findsOneWidget);
      expect(find.text('So far today'), findsNothing);
      expect(_chart, findsOneWidget);
    },
  );

  testWidgets(
    "Given nothing is due today, when adherence shows, then no percentage is shown, never 0%",
    (tester) async {
      final api = _ProgressApi(
        adherence: (from, to) => _response(from, to, {
          to: _planDay(to, planned: 2, upcoming: 2, today: true),
        }),
      );
      await _pump(tester, api);
      await _show(tester, find.text('So far today'));
      expect(find.text('Nothing due yet'), findsOneWidget);
      expect(_inSection(find.textContaining('%')), findsNothing);
      expect(
        find.text('2 meals are not due yet and are not counted.'),
        findsOneWidget,
      );
      expect(
        tester
            .getSemantics(
              find.byKey(const Key('client_progress_adherence_today')),
            )
            .label,
        'So far today, nothing due yet. 0 logged, 0 skipped, 0 not recorded, '
        '2 upcoming.',
      );
    },
  );

  testWidgets(
    "Given no planned meals and no weights, when progress loads, then empty states are shown",
    (tester) async {
      final api = _ProgressApi(weights: const [], adherence: _response);
      await _pump(tester, api);
      await _show(
        tester,
        find.byKey(const Key('client_progress_adherence_empty')),
      );
      expect(
        find.text('No meals were planned for this client in the last 7 days.'),
        findsOneWidget,
      );
      expect(find.textContaining('No weight history yet.'), findsOneWidget);
      expect(_chart, findsNothing);
      expect(find.text('So far today'), findsNothing);
    },
  );

  testWidgets(
    "Given the weight section, when the user changes the weight period, then the page updates without another read",
    (tester) async {
      final api = _ProgressApi(weights: [_weight(1, 70.2), _weight(20, 72.0)]);
      await _pump(tester, api);
      final unavailable = find.byKey(
        const Key('client_progress_trend_unavailable'),
      );
      await _show(tester, unavailable);
      expect(_chart, findsNothing);
      await _tap(
        tester,
        find.byKey(const Key('client_progress_show_all_time')),
      );
      expect(_chartDates(tester), [_nepalDay(20), _nepalDay(1)]);
      await _tap(
        tester,
        find.byKey(const ValueKey('client_progress_period_week')),
      );
      expect(unavailable, findsOneWidget);
      await _tap(
        tester,
        find.byKey(const ValueKey('client_progress_period_month')),
      );
      expect(_chartDates(tester), hasLength(2));
      expect(api.weightReads, 1);
      expect(api.adherenceReads, 1);
    },
  );

  testWidgets(
    "Given the progress page, when the user refreshes it, then both progress reads reload",
    (tester) async {
      final api = _ProgressApi();
      await _pump(tester, api);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(api.weightReads, 2);
      expect(api.adherenceReads, 2);
      // Scrolling the section away and back sends nothing more.
      await _show(tester, find.text('67%'));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 4000));
      await tester.pumpAndSettle();
      await _show(tester, _weightCard);
      expect([api.weightReads, api.adherenceReads], [2, 2]);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given client progress at 320px and 2x text (${mode.name}), when it opens, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _pump(tester, _ProgressApi(), mode: mode, textScale: 2);
        await _show(tester, _chart);
        await _show(tester, find.text('So far today'));
        await _show(tester, find.text('67%'));
        expect(tester.takeException(), isNull);
        final box = tester.getRect(_adherenceCard);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
      },
    );
  }
}
