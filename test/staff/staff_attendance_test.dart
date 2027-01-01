import 'dart:async';

import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/staff/screens/staff_shifts_page.dart';
import 'package:fitnep/staff/widgets/my_attendance_card.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/staff/providers/team_schedule_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/empty_notifications.dart';
import '../support/staff_attendance.dart';

final _monday = DateTime.utc(2027, 2);

/// Monday, 6:45 AM in Nepal: check-in for the morning shift is open.
final _mondayMorning = DateTime.utc(2027, 2, 1, 1);

final _card = find.byKey(MyAttendanceCard.cardKey);
final _checkIn = find.byKey(MyAttendanceCard.checkInKey('a-m'));
final _checkOut = find.byKey(MyAttendanceCard.checkOutKey('a-m'));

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

void main() {
  group('My attendance card', () {
    // Attendance uses the server's time, never the phone's. The app must not
    // say "Checked in" before the server confirmed it.
    testWidgets(
      'Given a staff member, when they tap check-in once, then one check-in shows the server time',
      (tester) async {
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
      },
    );
  });
}

extension on String {}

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
