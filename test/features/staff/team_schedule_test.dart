import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/staff/staff_shift.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/shared/formats.dart';
import 'package:fitnep/view/staff/pages/staff_shifts_page.dart';
import 'package:fitnep/view/staff/widgets/my_attendance_card.dart';
import 'package:fitnep/view/staff/widgets/team_schedule_day.dart';
import 'package:fitnep/view/staff/widgets/team_schedule_week_strip.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/staff/team_schedule_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/staff_attendance.dart';
import '../../support/team_schedule.dart';

// January 31, 2027 is a Sunday, so the week runs from January 31 to
// February 6. Fictional names only.
final _sunday = DateTime.utc(2027, 1, 31);
final _monday = DateTime.utc(2027, 2);
final _saturday = DateTime.utc(2027, 2, 6);
final _nextSunday = DateTime.utc(2027, 2, 7);

/// Monday, February 1, 2:00 AM in Nepal; still January 31 in UTC.
final _mondayNight = DateTime.utc(2027, 1, 31, 20, 15);

final _morningCard = find.byKey(
  TeamScheduleDay.shiftKey(StaffShiftType.morning),
);
final _eveningCard = find.byKey(
  TeamScheduleDay.shiftKey(StaffShiftType.evening),
);
final _nightCard = find.byKey(TeamScheduleDay.shiftKey(StaffShiftType.night));
final _continuing = find.byKey(TeamScheduleDay.continuingKey);
final _gap = find.byKey(TeamScheduleDay.gapKey);
final _today = find.byKey(const Key('team_schedule_today'));

void main() {
  group('response parsing', () {
    test('reads UTC times and shows them in Nepal time', () {
      final shift = StaffShift.fromJson({
        'id': 's1',
        'staff_name': 'Bina Rai',
        'is_own': true,
        'date': '2027-01-31',
        'shift_type': 'night',
        'starts_at': '2027-01-31T16:15:00.000Z',
        'ends_at': '2027-02-01T00:15:00.000Z',
      });
      expect(shift.staffName, 'Bina Rai');
      expect(shift.isOwn, isTrue);
      expect(shift.date, _sunday);
      expect(shift.type, StaffShiftType.night);
      expect(shift.nepalStart, DateTime.utc(2027, 1, 31, 22));
      expect(shift.nepalEnd, DateTime.utc(2027, 2, 1, 6));
      expect(_plain(formatTime(shift.nepalStart)), '10:00 PM');
      expect(_plain(formatTime(shift.nepalEnd)), '6:00 AM');
    });

    test('the official times of the three shifts', () {
      String times(StaffShiftType type) {
        final (:start, :end) = type.officialTimes(_sunday);
        return _plain('${formatDateTime(start)} – ${formatDateTime(end)}');
      }

      expect(
        times(StaffShiftType.morning),
        'Jan 31, 2027 7:00 AM – Jan 31, 2027 3:00 PM',
      );
      expect(
        times(StaffShiftType.evening),
        'Jan 31, 2027 3:00 PM – Jan 31, 2027 10:00 PM',
      );
      expect(
        times(StaffShiftType.night),
        'Jan 31, 2027 10:00 PM – Feb 1, 2027 6:00 AM',
      );
    });

    test('refuses a damaged shift instead of guessing', () {
      final valid = teamShiftJson('s1', 'Bina Rai', _sunday, 'morning');
      expect(StaffShift.fromJson(valid).id, 's1');
      for (final change in <String, Object?>{
        'id': null,
        'staff_name': null,
        'is_own': 'yes',
        'date': '2027-02-30',
        'shift_type': 'afternoon',
        'starts_at': '2027-01-31T07:00:00', // No time zone.
        'ends_at': '2027-01-30T01:15:00.000Z', // Before the start.
      }.entries) {
        expect(
          () => StaffShift.fromJson({...valid, change.key: change.value}),
          throwsFormatException,
          reason: change.key,
        );
      }
    });

    test('weeks start on Sunday, across months and years', () {
      expect(weekStartOf(_sunday), _sunday);
      expect(weekStartOf(_monday), _sunday);
      expect(weekStartOf(_saturday), _sunday);
      expect(weekStartOf(_nextSunday), _nextSunday);
      expect(nepalDate(_mondayNight), _monday);
      expect(formatDateRange(_sunday, _saturday), 'Jan 31 – Feb 6, 2027');
      expect(
        formatDateRange(_nextSunday, DateTime.utc(2027, 2, 13)),
        'Feb 7 – 13, 2027',
      );
      expect(
        formatDateRange(DateTime.utc(2026, 12, 27), DateTime.utc(2027, 1, 2)),
        'Dec 27, 2026 – Jan 2, 2027',
      );
    });
  });

  group('week', () {
    testWidgets('shows the week, today, names, times and one’s own shifts', (
      tester,
    ) async {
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
    });

    testWidgets('previous, next and today; a week is requested once', (
      tester,
    ) async {
      final api = await _open(tester, [
        teamShiftJson('a', 'Asha Gurung', _monday, 'morning'),
        teamShiftJson('b', 'Bina Rai', DateTime.utc(2027, 2, 8), 'morning'),
      ]);
      expect(_today, findsNothing);

      await _tap(tester, find.byTooltip('Next week'));
      expect(find.text('Feb 7 – 13, 2027'), findsOneWidget);
      expect(find.text('This week'), findsNothing);
      expect(find.text('Monday, February 8'), findsOneWidget);
      expect(find.text('Bina Rai'), findsOneWidget);
      expect(find.text('Asha Gurung'), findsNothing);
      expect(api.calls.last, '2027-02-06..2027-02-13');

      await _tap(tester, find.byTooltip('Previous week'));
      expect(find.text('Asha Gurung'), findsOneWidget);
      await _tap(tester, find.byTooltip('Previous week'));
      expect(find.text('Jan 24 – 30, 2027'), findsOneWidget);

      await _tap(tester, _today);
      expect(find.text('Jan 31 – Feb 6, 2027'), findsOneWidget);
      expect(find.text('Monday, February 1'), findsOneWidget);
      expect(_today, findsNothing);
      // Choosing a day asks for nothing new either.
      await _selectDay(tester, DateTime.utc(2027, 2, 3));
      expect(find.text('Wednesday, February 3'), findsOneWidget);
      expect(_today, findsOneWidget);
      expect(api.calls, [
        '2027-01-30..2027-02-06',
        '2027-02-06..2027-02-13',
        '2027-01-23..2027-01-30',
      ]);
    });

    testWidgets('a late answer never replaces the week now shown', (
      tester,
    ) async {
      final first = Completer<void>();
      final api = _Api([
        teamShiftJson('a', 'Asha Gurung', _monday, 'morning'),
        teamShiftJson('b', 'Bina Rai', DateTime.utc(2027, 2, 8), 'morning'),
      ]);
      api.wait = (call) => call == 1 ? first.future : Future.value();
      await _pump(tester, api);
      expect(find.byType(FitLoadingState), findsOneWidget);

      await _tap(tester, find.byTooltip('Next week'));
      expect(find.text('Bina Rai'), findsOneWidget);
      first.complete();
      await tester.pumpAndSettle();
      expect(find.text('Bina Rai'), findsOneWidget);
      expect(find.text('Asha Gurung'), findsNothing);
      // The late answer still belongs to its own week.
      await _tap(tester, find.byTooltip('Previous week'));
      expect(find.text('Asha Gurung'), findsOneWidget);
      expect(api.calls, hasLength(2));
    });
  });

  group('overnight', () {
    testWidgets('a night shift continues after midnight, once', (tester) async {
      await _open(tester, [
        teamShiftJson('n', 'Bina Rai', _sunday, 'night', own: true),
      ]);
      expect(find.text('You have 1 shift in this week'), findsOneWidget);
      // Monday, 2:00 AM: the shift that began on Sunday is still running.
      await _show(tester, _continuing);
      expect(_textIn(tester, _continuing), [
        'Night shift, continuing',
        'Started Sun, Jan 31 at 10:00 PM · Ends 6:00 AM',
        'BR',
        'Bina Rai',
        'Your shift',
      ]);
      // It is not also listed as Monday's own night shift.
      await _show(tester, _nightCard);
      expect(_textIn(tester, _nightCard).last, 'Nobody is scheduled.');

      await _selectDay(tester, _sunday);
      expect(_continuing, findsNothing);
      await _show(tester, _nightCard);
      expect(_textIn(tester, _nightCard), contains('Bina Rai'));
      await _selectDay(tester, DateTime.utc(2027, 2, 2));
      expect(_continuing, findsNothing);
    });

    testWidgets('Saturday night continues into the next week’s Sunday', (
      tester,
    ) async {
      await _open(tester, [teamShiftJson('n', 'Bina Rai', _saturday, 'night')]);
      await _selectDay(tester, _saturday);
      expect(_continuing, findsNothing);

      await _tap(tester, find.byTooltip('Next week'));
      await _selectDay(tester, _nextSunday);
      await _show(tester, _continuing);
      expect(_textIn(tester, _continuing), [
        'Night shift, continuing',
        'Started Sat, Feb 6 at 10:00 PM · Ends 6:00 AM',
        'BR',
        'Bina Rai',
      ]);
      // It keeps the week from looking empty, but starts on none of its days.
      expect(find.byKey(TeamScheduleDay.emptyKey), findsNothing);
      expect(find.byKey(const Key('team_schedule_own_count')), findsNothing);
    });

    test('other Saturday shifts are not carried into the next week', () {
      final week = TeamScheduleWeek(_nextSunday, [
        StaffShift.fromJson(
          teamShiftJson('e', 'Bina Rai', _saturday, 'evening', own: true),
        ),
      ]);
      expect(week.continuingInto(_nextSunday), isEmpty);
      expect(week.ownShiftCount, 0);
      expect(week.isEmpty, isTrue);
    });

    testWidgets('today moves on at midnight in Nepal', (tester) async {
      // Sunday, 11:59 PM in Nepal.
      var now = DateTime.utc(2027, 1, 31, 18, 14);
      await _open(tester, const [], clock: () => now);
      expect(find.text('Sunday, January 31'), findsOneWidget);
      expect(_today, findsNothing);
      now = DateTime.utc(2027, 1, 31, 18, 15, 1);
      await tester.pump(const Duration(seconds: 61));
      // The chosen day stays; it is no longer today.
      expect(find.text('Sunday, January 31'), findsOneWidget);
      expect(find.text('Today · Nepal time'), findsNothing);
      await _tap(tester, _today);
      expect(find.text('Monday, February 1'), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('an empty week says so and keeps the coverage gap', (
      tester,
    ) async {
      await _open(tester, const []);
      expect(_gap, findsOneWidget);
      await _show(tester, find.byKey(TeamScheduleDay.emptyKey));
      expect(find.text('No shifts this week'), findsOneWidget);
      expect(find.text('Nobody is scheduled.'), findsNothing);
    });

    testWidgets('the 6–7 AM gap names nobody, on every day', (tester) async {
      await _open(tester, [teamShiftJson('n', 'Bina Rai', _sunday, 'night')]);
      for (var day = 0; day < 7; day++) {
        await _selectDay(tester, _sunday.add(Duration(days: day)));
        await _show(tester, _gap);
        expect(_textIn(tester, _gap), [
          'Coverage gap, 6:00 AM – 7:00 AM',
          'No shift covers this hour. Coverage arrangement managed by Admin.',
        ]);
      }
    });

    testWidgets('loading, then an error that can be tried again', (
      tester,
    ) async {
      final gate = Completer<void>();
      final api = _Api([teamShiftJson('a', 'Asha Gurung', _monday, 'morning')]);
      api.wait = (_) => gate.future;
      api.error = _failure(null, 'FitNep could not be reached.');
      await _pump(tester, api);
      expect(find.text('Loading the team schedule'), findsOneWidget);
      expect(find.text('Nobody is scheduled.'), findsNothing);
      expect(find.byKey(TeamScheduleDay.emptyKey), findsNothing);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Could not load the schedule'), findsOneWidget);
      expect(find.text('FitNep could not be reached.'), findsOneWidget);
      // A failure is never shown as an empty schedule, or retried by itself.
      expect(find.byKey(TeamScheduleDay.emptyKey), findsNothing);
      await tester.pump(const Duration(seconds: 30));
      expect(api.calls, hasLength(1));

      api.error = null;
      await _toTop(tester);
      await _tap(tester, find.byKey(const Key('fit_error_retry')));
      expect(find.text('Asha Gurung'), findsOneWidget);
      expect(find.byType(FitErrorState), findsNothing);
      expect(api.calls, hasLength(2));
    });

    testWidgets('an unreadable answer is an error, not an empty week', (
      tester,
    ) async {
      await _open(tester, [
        {...teamShiftJson('a', 'Asha', _monday, 'morning'), 'starts_at': 7},
      ]);
      expect(
        find.text('FitNep could not load the team schedule. Please try again.'),
        findsOneWidget,
      );
    });

    testWidgets('an ended session asks to sign in again', (tester) async {
      const message = 'Your session has ended. Please sign in again.';
      final api = _Api(const [])..error = _failure(401, message);
      await _pump(tester, api);
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
    });

    testWidgets('a failed refresh keeps the schedule; lost access hides it', (
      tester,
    ) async {
      final api = await _open(tester, [
        teamShiftJson('a', 'Asha Gurung', _monday, 'morning'),
      ]);
      api.error = _failure(503, 'FitNep is not available.');
      await _pullDown(tester);
      expect(api.calls, hasLength(2));
      expect(find.text('Asha Gurung'), findsOneWidget);
      expect(find.text('FitNep is not available.'), findsOneWidget);

      api.error = _failure(403, 'No access.');
      await _pullDown(tester);
      expect(find.text('Asha Gurung'), findsNothing);
      expect(find.text('Access denied'), findsOneWidget);
    });

    testWidgets('returning to the app reads the shown week again', (
      tester,
    ) async {
      final api = await _open(tester, [
        teamShiftJson('a', 'Asha Gurung', _monday, 'morning'),
      ]);
      api.shifts = [teamShiftJson('b', 'Bina Rai', _monday, 'morning')];
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(find.text('Bina Rai'), findsOneWidget);
      expect(find.text('Asha Gurung'), findsNothing);
      expect(api.calls, hasLength(2));
    });
  });

  testWidgets('staff can only look: no control changes a shift', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = await _open(tester, [
      teamShiftJson('a', 'Hari Shrestha', _monday, 'morning', own: true),
      teamShiftJson('b', 'Bina Rai', _monday, 'evening'),
    ]);
    expect(find.byType(FitPanelTile), findsNWidgets(2));
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    // Only the own attendance card links anywhere.
    expect(
      tester.widget(find.byWidgetPredicate((w) => w is TextButton)).key,
      MyAttendanceCard.historyKey,
    );
    expect(find.byType(PopupMenuButton), findsNothing);
    expect(
      tester
          .widgetList<IconButton>(find.byType(IconButton))
          .map((button) => button.tooltip),
      ['Previous week', 'Next week'],
    );
    for (final tile in tester.widgetList<FitPanelTile>(
      find.byType(FitPanelTile),
    )) {
      expect(tile.onTap, isNull);
    }
    expect(
      api.requests,
      unorderedEquals(['GET staff/shifts', 'GET staff/attendance']),
    );
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('320 px at 2x text, ${mode.name}', (tester) async {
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
    });
  }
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

Future<void> _pullDown(WidgetTester tester) async {
  await tester.fling(find.byType(FitPageList), const Offset(0, 400), 1000);
  await tester.pumpAndSettle();
}

AuthorizationRequestFailure _failure(int? status, String message) =>
    AuthorizationRequestFailure(
      message,
      host: 'api.example.test',
      type: status == null
          ? DioExceptionType.connectionError
          : DioExceptionType.badResponse,
      statusCode: status,
    );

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
