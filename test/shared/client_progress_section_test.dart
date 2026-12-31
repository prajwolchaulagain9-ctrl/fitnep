import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/shared/screens/client_records_page.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/client/providers/meal_adherence_provider.dart';
import 'package:fitnep/shared/widgets/ui/fitnep_ui.dart';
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
  _ProgressApi({List<Map<String, dynamic>>? weights})
    : adherence = _weekWithPlan,
      weightFailures = const [],
      adherenceFailures = const [],
      weights = weights ?? [_weight(1, 70.2), _weight(4, 70.9)];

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
  // The care team may read shared progress, but only the client reports it. The
  // dietitian sees the same server figures as the client.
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
}
