import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/staff/models/staff_shift.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/staff/screens/staff_shifts_page.dart';
import 'package:fitnep/staff/widgets/team_schedule_day.dart';
import 'package:fitnep/staff/widgets/team_schedule_week_strip.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/staff/providers/team_schedule_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/staff_attendance.dart';
import '../support/team_schedule.dart';
import '../support/each_case.dart';

// January 31, 2027 is a Sunday, so the week runs from January 31 to
// February 6. Fictional names only.
final _sunday = DateTime.utc(2027, 1, 31);
final _monday = DateTime.utc(2027, 2);
final _saturday = DateTime.utc(2027, 2, 6);

/// Monday, February 1, 2:00 AM in Nepal; still January 31 in UTC.
final _mondayNight = DateTime.utc(2027, 1, 31, 20, 15);

final _morningCard = find.byKey(
  TeamScheduleDay.shiftKey(StaffShiftType.morning),
);
final _eveningCard = find.byKey(
  TeamScheduleDay.shiftKey(StaffShiftType.evening),
);
final _nightCard = find.byKey(TeamScheduleDay.shiftKey(StaffShiftType.night));

void main() {
  group('week', () {
    // The schedule runs on Nepal dates. The test clock is a moment when Nepal
    // and UTC have different dates, where a wrong time zone would show the
    // wrong day.
    testWidgets(
      'Given a team schedule, when staff open it, then the week, today, names, times and personal shifts appear',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final api = await _open(tester, [
          teamShiftJson('m1', 'Asha Gurung', _monday, 'morning'),
          teamShiftJson('m2', 'Hari Shrestha', _monday, 'morning', own: true),
          teamShiftJson('e1', 'Bina Rai', _monday, 'evening'),
          teamShiftJson(
            'e2',
            'Hari Shrestha',
            DateTime.utc(2027, 2, 3),
            'evening',
            own: true,
          ),
        ]);
        expect(find.widgetWithText(AppBar, 'Team schedule'), findsOneWidget);
        expect(find.text('Jan 31 – Feb 6, 2027'), findsOneWidget);
        expect(find.text('This week'), findsOneWidget);
        for (var day = 0; day < 7; day++) {
          expect(_day(_sunday.add(Duration(days: day))), findsOneWidget);
        }
        // Today in Nepal, although the UTC date is still January 31.
        expect(find.text('Monday, February 1'), findsOneWidget);
        expect(find.text('Today · Nepal time'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Monday, February 1, today, you have a shift'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Wednesday, February 3, you have a shift'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Tuesday, February 2'), findsOneWidget);
        expect(find.text('You have 2 shifts in this week'), findsOneWidget);

        await _show(tester, _morningCard);
        expect(_textIn(tester, _morningCard), [
          'Morning',
          '7:00 AM – 3:00 PM',
          'AG',
          'Asha Gurung',
          'HS',
          'Hari Shrestha',
          'Your shift',
        ]);
        // Only one's own row carries the marker.
        expect(find.text('Your shift'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('team_schedule_shift_m2')),
            matching: find.text('Your shift'),
          ),
          findsOneWidget,
        );
        await _show(tester, _eveningCard);
        expect(_textIn(tester, _eveningCard), [
          'Evening',
          '3:00 PM – 10:00 PM',
          'BR',
          'Bina Rai',
        ]);
        await _show(tester, _nightCard);
        expect(_textIn(tester, _nightCard), [
          'Night',
          '10:00 PM – 6:00 AM the next day',
          'Nobody is scheduled.',
        ]);
        // One request, with the day before the week.
        expect(api.calls, ['2027-01-30..2027-02-06']);
        semantics.dispose();
      },
    );
  });

  testWidgetsForEach(
    'Given both colour modes, when the schedule renders at 320 pixels with 2x text, then content fits',
    bothModes,
    (tester, mode) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _open(
        tester,
        [
          teamShiftJson('n', 'Bishwokarma Tamang', _sunday, 'night', own: true),
          teamShiftJson('s', 'Asha Gurung', _saturday, 'morning', own: true),
        ],
        mode: mode,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      // The strip scrolls sideways and brings the chosen day into view.
      for (final day in [_monday, _sunday, _saturday]) {
        await _selectDay(tester, day);
        final strip = tester.getRect(
          find.byKey(const Key('team_schedule_week')),
        );
        final rect = tester.getRect(_day(day));
        expect(rect.left, greaterThanOrEqualTo(strip.left - 1));
        expect(rect.right, lessThanOrEqualTo(strip.right + 1));
        await _show(tester, _nightCard);
        expect(tester.takeException(), isNull);
      }
    },
  );
}

/// Newer `intl` data writes a narrow space before AM and PM.
String _plain(String text) => text.replaceAll('\u202f', ' ');

List<String> _textIn(WidgetTester tester, Finder parent) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(of: parent, matching: find.byType(Text)),
  ))
    _plain(text.data!),
];

Finder _day(DateTime day) => find.byKey(TeamScheduleWeekStrip.dayKey(day));

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

/// Back to the week, which starts below the My attendance card.
Future<void> _toTop(WidgetTester tester) async {
  tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position
      .jumpTo(0);
  await tester.pumpAndSettle();
  await _show(tester, find.byTooltip('Previous week'));
}

Future<void> _selectDay(WidgetTester tester, DateTime day) async {
  await _toTop(tester);
  await tester.ensureVisible(_day(day)); // Sideways too, with large text.
  await tester.pumpAndSettle();
  await _tap(tester, _day(day));
  await _toTop(tester);
}

Future<_Api> _open(
  WidgetTester tester,
  List<Map<String, dynamic>> shifts, {
  DateTime Function()? clock,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  final api = _Api(shifts);
  await _pump(tester, api, clock: clock, mode: mode, textScale: textScale);
  await tester.pumpAndSettle();
  return api;
}

Future<void> _pump(
  WidgetTester tester,
  _Api api, {
  DateTime Function()? clock,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) => tester.pumpWidget(
  ProviderScope(
    retry: (_, _) => null,
    overrides: [
      authorizationRepositoryProvider.overrideWithValue(api),
      accountSessionProvider.overrideWithValue(
        AsyncData(
          FitNepAccount.fromJson(const {
            'id': 'staff-1',
            'role': 'staff',
            'account_status': 'active',
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-01T00:00:00Z',
            'full_name': 'Hari Shrestha',
            'email': 'hari@example.test',
          }),
        ),
      ),
      teamScheduleClockProvider.overrideWithValue(clock ?? () => _mondayNight),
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
      home: const StaffShiftsPage(),
    ),
  ),
);

/// Answers like the server: the shifts that start in the requested period.
class _Api extends Fake implements AuthorizationRepository {
  _Api(this.shifts);

  List<Map<String, dynamic>> shifts;
  Object? error;
  Future<void> Function(int call)? wait;

  /// The requested periods, and every method and path.
  final calls = <String>[];
  final requests = <String>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    final from = query!['from'] as String;
    final to = query['to'] as String;
    requests.add('$method $path');
    if (path == 'staff/attendance') {
      return attendancePeriodJson(query, now: _mondayNight);
    }
    calls.add('$from..$to');
    await wait?.call(calls.length);
    if (error case final error?) throw error;
    return {
      'from': from,
      'to': to,
      'shifts': [
        for (final shift in shifts)
          if ((shift['date'] as String).compareTo(from) >= 0 &&
              (shift['date'] as String).compareTo(to) <= 0)
            shift,
      ],
    };
  }
}
