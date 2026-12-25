import 'dart:async';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/model/staff/staff_attendance.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/shared/formats.dart';
import 'package:fitnep/view/staff/pages/staff_attendance_page.dart';
import 'package:fitnep/view/staff/pages/staff_home_page.dart';
import 'package:fitnep/view/staff/pages/staff_shifts_page.dart';
import 'package:fitnep/view/staff/widgets/my_attendance_card.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/staff/team_schedule_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/empty_notifications.dart';
import '../../support/staff_attendance.dart';

// Sunday, January 31 to Saturday, February 6, 2027. Fictional data only.
final _sunday = DateTime.utc(2027, 1, 31);
final _monday = DateTime.utc(2027, 2);
final _tuesday = DateTime.utc(2027, 2, 2);

/// Monday, 6:45 AM in Nepal: check-in for the morning shift is open.
final _mondayMorning = DateTime.utc(2027, 2, 1, 1);

/// Monday, 2:00 AM in Nepal; still January 31 in UTC.
final _mondayNight = DateTime.utc(2027, 1, 31, 20, 15);

final _card = find.byKey(MyAttendanceCard.cardKey);
final _checkIn = find.byKey(MyAttendanceCard.checkInKey('a-m'));
final _checkOut = find.byKey(MyAttendanceCard.checkOutKey('a-m'));
final _tile = find.byKey(const Key('staff_home_shift_tile'));

Map<String, dynamic> _openMorning() => attendanceItemJson(
  'm',
  _monday,
  'morning',
  state: 'check_in_open',
  canCheckIn: true,
);

final _checkedIn = attendanceRecordJson(
  'm',
  _monday,
  'morning',
  checkIn: DateTime.utc(2027, 2, 1, 6, 45),
  arrival: 'early',
  changes: {'early_seconds': 900},
);

final _checkedOut = attendanceRecordJson(
  'm',
  _monday,
  'morning',
  checkIn: DateTime.utc(2027, 2, 1, 6, 45),
  checkOut: DateTime.utc(2027, 2, 1, 15, 12, 5),
  arrival: 'early',
  changes: {
    'early_seconds': 900,
    'within_shift_seconds': 28800,
    'extra_seconds': 725,
    'extra_hours': {
      'status': 'pending',
      'seconds': 725,
      'decided_at': null,
      'staff_reason': null,
    },
  },
);

void main() {
  group('response', () {
    test('durations are exact to the second', () {
      for (final (seconds, text) in [
        (0, '0 s'),
        (59, '59 s'),
        (60, '1 min'),
        (725, '12 min 5 s'),
        (3600, '1 h'),
        (3605, '1 h 5 s'),
        (30425, '8 h 27 min 5 s'),
      ]) {
        expect(formatSeconds(seconds), text);
      }
    });

    test('a damaged answer is refused instead of guessed', () {
      final valid = attendanceItemJson(
        'm',
        _monday,
        'morning',
        attendance: _checkedOut,
      );
      final item = AttendanceItem.fromJson(valid);
      expect(item.attendance!.extraSeconds, 725);
      for (final change in <String, Object?>{
        'state': 'sleeping',
        'can_check_in': 'yes',
        'starts_at': '2027-02-01T07:00:00', // No time zone.
        'shift_type': 'afternoon',
        'shift_id': null, // Neither a shift nor an exception.
        'attendance': {..._checkedOut, 'arrival': 'soon'},
      }.entries) {
        expect(
          () => AttendanceItem.fromJson({...valid, change.key: change.value}),
          throwsFormatException,
          reason: change.key,
        );
      }
      expect(
        () => AttendancePeriod.fromJson(const {'items': []}),
        throwsFormatException,
      );
    });

    test('the page needs the staff-only attendance permission', () {
      final permission = permissionForRoute(AppRoutes.staffAttendance)!;
      expect(permission, 'record_own_attendance');
      for (final role in FitNepRole.values) {
        expect(
          AuthorizationService(role).hasPermission(permission),
          role == FitNepRole.staff,
          reason: role.name,
        );
      }
    });
  });

  group('My attendance card', () {
    testWidgets('one tap checks in, once, and shows the server’s time', (
      tester,
    ) async {
      final api = AttendanceApi(_mondayMorning, [_openMorning()])
        ..results['m'] = _checkedIn;
      await _open(tester, api);
      expect(
        _textIn(tester, _card),
        containsAllInOrder([
          'My attendance',
          'Today, in Nepal time',
          'Morning shift',
          '7:00 AM – 3:00 PM',
          'Check-in open',
          'Check in',
        ]),
      );
      final gate = Completer<void>();
      api.wait = (method) => method == 'POST' ? gate.future : Future.value();
      await tester.tap(_checkIn);
      await tester.tap(_checkIn, warnIfMissed: false);
      await tester.pump();
      // Nothing is claimed before the server has answered.
      expect(find.text('Saving…'), findsOneWidget);
      expect(find.textContaining('Checked in'), findsNothing);
      expect(tester.widget<FilledButton>(_checkIn).onPressed, isNull);

      gate.complete();
      await tester.pumpAndSettle();
      expect(api.count('POST staff/attendance/check-in'), 1);
      expect(api.bodies, [
        {'shift_id': 'm'},
      ]);
      expect(_plain(_snack(tester)), 'Checked in at 6:45 AM, Nepal time.');
      final texts = _textIn(tester, _card);
      expect(
        texts,
        containsAllInOrder(['Checked in', 'Early', 'Check-in', '6:45 AM']),
      );
      expect(texts, containsAllInOrder(['Before the start', '15 min']));
      // No running timer: hours appear after the check-out.
      expect(texts, isNot(contains('Total time recorded')));
      expect(_checkIn, findsNothing);
      expect(_checkOut, findsOneWidget);
    });

    testWidgets('checking out asks first and then shows the exact hours', (
      tester,
    ) async {
      final api =
          AttendanceApi(DateTime.utc(2027, 2, 1, 9, 27), [
              attendanceItemJson(
                'm',
                _monday,
                'morning',
                attendance: _checkedIn,
              ),
            ])
            ..open = _checkedIn
            ..results['m'] = _checkedOut;
      await _open(tester, api);
      await _tap(tester, _checkOut);
      expect(find.byKey(const Key('check_out_dialog')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('check_out_cancel')));
      expect(api.bodies, isEmpty);

      await _tap(tester, _checkOut);
      await _tap(tester, find.byKey(const Key('check_out_confirm')));
      expect(api.count('POST staff/attendance/a-m/check-out'), 1);
      expect(api.bodies, [isEmpty]);
      final texts = _textIn(tester, _card);
      expect(
        texts,
        containsAllInOrder([
          'Checked out',
          'Early',
          'Extra time pending',
          'Check-in',
          '6:45 AM',
          'Check-out',
          '3:12 PM',
          'Within the scheduled time',
          '8 h',
          'Extra time after the end',
          '12 min 5 s',
          'Total time recorded',
          '8 h 27 min 5 s',
        ]),
      );
      expect(find.text('An admin decides about this time.'), findsOneWidget);
      expect(_checkOut, findsNothing);
    });

    testWidgets('a lost answer is checked before anything is claimed', (
      tester,
    ) async {
      final api = AttendanceApi(_mondayMorning, [_openMorning()])
        ..results['m'] = _checkedIn
        ..saveError = attendanceFailure(null, 'No connection.');
      await _open(tester, api);
      // It never arrived: say so, and offer the button again.
      await _tap(tester, _checkIn);
      expect(
        _snack(tester),
        'FitNep could not confirm your check-in. Check your connection and '
        'try again; it will not be recorded twice.',
      );
      expect(_checkIn, findsOneWidget);
      expect(api.count('POST staff/attendance/check-in'), 1);

      // It arrived, but the answer was lost.
      api
        ..saveError = null
        ..loseAnswers = true;
      await _tap(tester, _checkIn);
      expect(_plain(_snack(tester)), 'Checked in at 6:45 AM, Nepal time.');
      expect(_checkOut, findsOneWidget);
      expect(api.count('POST staff/attendance/check-in'), 2);
    });

    testWidgets('a refusal shows the server’s reason and reads again', (
      tester,
    ) async {
      final api = AttendanceApi(_mondayMorning, [_openMorning()])
        ..saveError = attendanceFailure(
          409,
          'This shift was cancelled.',
          code: 'shift-cancelled',
        );
      await _open(tester, api);
      api.items = [];
      await _tap(tester, _checkIn);
      expect(_snack(tester), 'This shift was cancelled.');
      expect(_checkIn, findsNothing);
      expect(find.text('You have no shift today.'), findsOneWidget);
    });

    testWidgets('a night shift stays in view after midnight', (tester) async {
      final night = attendanceRecordJson(
        'm',
        _sunday,
        'night',
        checkIn: DateTime.utc(2027, 1, 31, 22, 15, 30),
        arrival: 'late',
        changes: {'late_seconds': 930},
      );
      await _open(
        tester,
        AttendanceApi(_mondayNight, [
          attendanceItemJson('m', _sunday, 'night', attendance: night),
        ])..open = night,
      );
      expect(
        _textIn(tester, _card),
        containsAllInOrder([
          'Night shift',
          'Sun, Jan 31 · 10:00 PM – 6:00 AM the next day',
          'Checked in',
          'Late',
          '10:15 PM',
          'Arrived late by',
          '15 min 30 s',
          'Check out',
        ]),
      );
    });

    testWidgets('a missing checkout, however old, waits for an admin', (
      tester,
    ) async {
      final old = attendanceRecordJson(
        'old',
        DateTime.utc(2027, 1, 20),
        'evening',
        checkIn: DateTime.utc(2027, 1, 20, 15),
        changes: {'state': 'missing_checkout', 'can_check_out': false},
      );
      await _open(
        tester,
        AttendanceApi(_mondayMorning, [
          attendanceItemJson('m', _monday, 'morning', state: 'check_in_open'),
        ])..open = old,
      );
      expect(find.text('You did not check out'), findsOneWidget);
      expect(find.textContaining('An admin will review'), findsOneWidget);
      expect(
        find.text('Wed, Jan 20 · 3:00 PM – 10:00 PM'.nnbsp),
        findsOneWidget,
      );
      // The server allows nothing else until it is settled.
      expect(find.byType(FilledButton), findsNothing);
      expect(
        find.text('You can check in here once no other attendance is open.'),
        findsOneWidget,
      );
    });

    testWidgets('an approved exception shows its reason and checks in', (
      tester,
    ) async {
      final api = AttendanceApi(_mondayMorning, [
        attendanceItemJson(
          'm',
          _monday,
          'morning',
          state: 'check_in_open',
          canCheckIn: true,
          exceptionReason: 'Cover for the morning team.',
        ),
      ])..results['m'] = {..._checkedIn, 'shift_type': null};
      await _open(tester, api);
      expect(
        _textIn(tester, _card),
        containsAllInOrder([
          'Approved exception',
          'Reason for this exception',
          'Cover for the morning team.',
        ]),
      );
      await _tap(tester, _checkIn);
      expect(api.bodies, [
        {'exception_id': 'm'},
      ]);
      expect(_checkOut, findsOneWidget);
    });

    testWidgets('without a shift today it names the next one', (tester) async {
      await _open(
        tester,
        AttendanceApi(_mondayMorning, [
          attendanceItemJson('m', _tuesday, 'morning'),
        ]),
      );
      expect(
        _textIn(tester, _card),
        containsAllInOrder([
          'You have no shift today.',
          'Next',
          'Morning shift',
          'Tue, Feb 2 · 7:00 AM – 3:00 PM',
          'Upcoming',
          'Check-in opens at 6:30 AM.',
        ]),
      );
      expect(_checkIn, findsNothing);
    });

    testWidgets('check-in appears by itself when it opens', (tester) async {
      // Monday, 6:29 AM.
      final api = AttendanceApi(DateTime.utc(2027, 2, 1, 0, 44), [
        attendanceItemJson('m', _monday, 'morning'),
      ]);
      await _open(tester, api);
      expect(_checkIn, findsNothing);
      api
        ..now = DateTime.utc(2027, 2, 1, 0, 45, 1)
        ..items = [_openMorning()];
      await tester.pump(const Duration(seconds: 62));
      await tester.pumpAndSettle();
      expect(_checkIn, findsOneWidget);
      expect(api.requests, hasLength(2));
    });

    testWidgets('loading, error and no access are never an empty day', (
      tester,
    ) async {
      final gate = Completer<void>();
      final api = AttendanceApi(_mondayMorning)
        ..wait = ((_) => gate.future)
        ..readError = attendanceFailure(503, 'FitNep is not available.');
      await _pump(tester, api);
      await tester.pump();
      expect(
        find.descendant(of: _card, matching: find.byType(FitSpinner)),
        findsOneWidget,
      );
      expect(find.text('You have no shift today.'), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Could not load your attendance'), findsOneWidget);
      expect(find.text('FitNep is not available.'), findsOneWidget);
      expect(find.text('You have no shift today.'), findsNothing);
      // Nothing is retried by itself.
      await tester.pump(const Duration(seconds: 30));
      expect(api.requests, hasLength(1));

      api.readError = null;
      await _tap(tester, find.byKey(MyAttendanceCard.retryKey));
      expect(find.text('You have no shift today.'), findsOneWidget);
      expect(
        find.text('Nothing is scheduled for the next 7 days.'),
        findsOneWidget,
      );
    });

    testWidgets('a failed refresh keeps the card; lost access clears it', (
      tester,
    ) async {
      final api = AttendanceApi(_mondayMorning, [_openMorning()]);
      await _open(tester, api);
      api.readError = attendanceFailure(503, 'FitNep is not available.');
      await _pullDown(tester);
      expect(_snack(tester), 'FitNep is not available.');
      expect(_checkIn, findsOneWidget);
      api.readError = attendanceFailure(403, 'No access.');
      await _pullDown(tester);
      expect(_checkIn, findsNothing);
      expect(find.text('Attendance not available'), findsOneWidget);
      expect(find.byKey(MyAttendanceCard.retryKey), findsNothing);
    });

    testWidgets('another account never sees or gets the previous answers', (
      tester,
    ) async {
      final accounts = StreamController<FitNepAccount?>()..add(_account('one'));
      addTearDown(accounts.close);
      final api = AttendanceApi(_mondayMorning, [_openMorning()])
        ..results['m'] = _checkedIn;
      await _open(tester, api, accounts: accounts.stream);
      final gate = Completer<void>();
      api.wait = (method) => method == 'POST' ? gate.future : Future.value();
      await tester.tap(_checkIn);
      await tester.pump();
      accounts.add(_account('two'));
      api.items = [];
      await tester.pumpAndSettle();
      expect(find.text('You have no shift today.'), findsOneWidget);
      gate.complete();
      await tester.pump();
      expect(find.text('Morning shift'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('weekly page', () {
    testWidgets('shows a week with hours, decisions and reasons', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = AttendanceApi(_mondayMorning, [
        attendanceItemJson('s', _sunday, 'morning', state: 'not_checked_in'),
        attendanceItemJson(
          'm',
          _monday,
          'morning',
          attendance: {
            ..._checkedOut,
            'extra_hours': {
              'status': 'approved',
              'seconds': 725,
              'decided_at': '2027-02-01T10:00:00.000Z',
              'staff_reason': 'Thank you for staying.',
              // Admin fields the server never sends to staff.
              'internal_note': 'SECRET NOTE',
              'decided_by_name': 'SECRET ADMIN',
            },
          },
        ),
        attendanceItemJson(
          'u',
          _tuesday,
          'evening',
          attendance: attendanceRecordJson(
            'u',
            _tuesday,
            'evening',
            checkIn: DateTime.utc(2027, 2, 2, 15),
            changes: {
              'state': 'finish_unverified',
              'finish_unverified': true,
              'can_check_out': false,
              'resolution': {
                'at': '2027-02-03T10:00:00.000Z',
                'staff_reason': 'Nobody could confirm it.',
                'by_name': 'SECRET ADMIN',
              },
            },
          ),
        ),
      ]);
      await _open(tester, api, page: const StaffAttendancePage());
      expect(find.text('Jan 31 – Feb 6, 2027'), findsOneWidget);
      expect(find.text('This week'), findsOneWidget);
      expect(find.text('No check-in was recorded.'), findsOneWidget);
      expect(
        _textIn(tester, find.byKey(const ValueKey('attendance_a-m'))),
        containsAllInOrder([
          'Morning shift',
          'Mon, Feb 1 · 7:00 AM – 3:00 PM',
          'Checked out',
          'Early',
          'Extra time approved',
          '12 min 5 s',
          '8 h 27 min 5 s',
          'Reason: Thank you for staying.',
        ]),
      );
      expect(
        _textIn(tester, find.byKey(const ValueKey('attendance_a-u'))),
        containsAllInOrder([
          'Finish not verified',
          'Your finish time could not be verified',
          'No hours are recorded for this shift.\n'
              'Reason: Nobody could confirm it.',
        ]),
      );
      expect(find.textContaining('SECRET'), findsNothing);
      // Read-only: checking in is on the Shifts tab.
      expect(find.byType(FilledButton), findsNothing);
      expect(api.requests, ['GET staff/attendance 2027-01-31..2027-02-06']);

      await _tap(tester, find.byTooltip('Next week'));
      expect(find.byKey(const Key('attendance_empty')), findsOneWidget);
      expect(api.requests.last, 'GET staff/attendance 2027-02-07..2027-02-13');
      await _tap(tester, find.byKey(const Key('attendance_this_week')));
      expect(find.text('This week'), findsOneWidget);
    });

    testWidgets('error, try again, no access, and reading on return', (
      tester,
    ) async {
      final api = AttendanceApi(_mondayMorning)
        ..readError = attendanceFailure(503, 'FitNep is not available.');
      await _open(tester, api, page: const StaffAttendancePage());
      expect(find.text('Could not load your attendance'), findsOneWidget);
      expect(find.byKey(const Key('attendance_empty')), findsNothing);
      api.readError = null;
      await _tap(tester, find.byKey(const Key('fit_error_retry')));
      expect(find.byKey(const Key('attendance_empty')), findsOneWidget);

      api.items = [_openMorning()];
      _resume(tester);
      await tester.pumpAndSettle();
      expect(find.text('Morning shift'), findsOneWidget);

      api.readError = attendanceFailure(403, 'No access.');
      await _pullDown(tester);
      expect(find.text('Morning shift'), findsNothing);
      expect(find.text('Access denied'), findsOneWidget);
    });
  });

  group('Home tile', () {
    for (final (name, items, texts) in [
      (
        'the shift',
        [_openMorning()],
        ['Morning', '7:00 AM – 3:00 PM · Check-in open'],
      ),
      ('no shift', <Map<String, dynamic>>[], ['None', 'No shift today']),
      (
        'an exception',
        [
          attendanceItemJson(
            'm',
            _monday,
            'evening',
            exceptionReason: 'Extra help.',
          ),
        ],
        ['Exception', '3:00 PM – 10:00 PM · Upcoming'],
      ),
    ]) {
      testWidgets('shows $name', (tester) async {
        await _open(
          tester,
          AttendanceApi(_mondayMorning, items),
          page: const StaffHomePage(),
        );
        expect(_textIn(tester, _tile), ["Today's shift", ...texts]);
      });
    }

    testWidgets('a failure is "Not available", never "None"', (tester) async {
      await _open(
        tester,
        AttendanceApi(_mondayMorning)
          ..readError = attendanceFailure(503, 'FitNep is not available.'),
        page: const StaffHomePage(),
      );
      expect(_textIn(tester, _tile), ["Today's shift", '—', 'Not available']);
    });
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('320 px at 2x text, ${mode.name}', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final page in [
        const StaffShiftsPage(),
        const StaffAttendancePage(),
        const StaffHomePage(),
      ]) {
        final api = AttendanceApi(_mondayMorning, [
          attendanceItemJson('m', _monday, 'morning', attendance: _checkedOut),
          attendanceItemJson(
            'e',
            _monday,
            'evening',
            state: 'check_in_open',
            canCheckIn: true,
            exceptionReason: 'Cover for a colleague who is away this evening.',
          ),
        ]);
        await _open(tester, api, page: page, mode: mode, textScale: 2);
        expect(tester.takeException(), isNull, reason: '$page');
        await tester.fling(
          find.byType(Scrollable).first,
          const Offset(0, -3000),
          3000,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$page scrolled');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}

extension on String {
  /// The narrow space `intl` writes before AM and PM.
  String get nnbsp =>
      replaceAllMapped(RegExp(' (AM|PM)'), (m) => '\u202f${m[1]}');
}

String _plain(String text) => text.replaceAll('\u202f', ' ');

List<String> _textIn(WidgetTester tester, Finder parent) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(of: parent, matching: find.byType(Text)),
  ))
    _plain(text.data!),
];

String _snack(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)),
    )
    .data!;

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _pullDown(WidgetTester tester) async {
  await tester.fling(find.byType(FitPageList), const Offset(0, 400), 1000);
  await tester.pumpAndSettle();
}

void _resume(WidgetTester tester) {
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
}

FitNepAccount _account(String id) => FitNepAccount.fromJson({
  'id': id,
  'role': 'staff',
  'account_status': 'active',
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
  'full_name': 'Hari Shrestha',
  'email': 'hari@example.test',
});

Future<void> _open(
  WidgetTester tester,
  AttendanceApi api, {
  Widget page = const StaffShiftsPage(),
  Stream<FitNepAccount?>? accounts,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  await _pump(
    tester,
    api,
    page: page,
    accounts: accounts,
    mode: mode,
    textScale: textScale,
  );
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester,
  AttendanceApi api, {
  Widget page = const StaffShiftsPage(),
  Stream<FitNepAccount?>? accounts,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) => tester.pumpWidget(
  ProviderScope(
    retry: (_, _) => null,
    overrides: [
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationControllerProvider.overrideWith(EmptyNotifications.new),
      if (accounts == null)
        accountSessionProvider.overrideWithValue(AsyncData(_account('one')))
      else
        accountSessionProvider.overrideWith((ref) => accounts),
      teamScheduleClockProvider.overrideWithValue(() => api.now),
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
      home: page,
    ),
  ),
);
