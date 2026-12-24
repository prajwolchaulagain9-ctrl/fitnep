import 'dart:async';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/staff/admin_attendance.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/admin/pages/admin_attendance_page.dart';
import 'package:fitnep/view/admin/pages/attendance_details_page.dart';
import 'package:fitnep/view/admin/pages/attendance_exception_form_page.dart';
import 'package:fitnep/view/admin/pages/attendance_forms.dart';
import 'package:fitnep/view/admin/widgets/admin_reason_fields.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/role_menu.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/staff/team_schedule_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/staff_attendance.dart';
import '../dietitian/dietitian_fakes.dart' show NoNotifications;
import 'admin_fakes.dart';

// Sunday, January 31 to Saturday, February 6, 2027. Fictional data only.
final _sunday = DateTime.utc(2027, 1, 31);
final _monday = DateTime.utc(2027, 2);

/// Monday, 9:00 PM in Nepal: self check-out for the morning shift has closed.
final _now = DateTime.utc(2027, 2, 1, 15, 15);

final _resolve = find.byKey(AttendanceDetailsPage.resolveKey);
final _approve = find.byKey(AttendanceDetailsPage.approveKey);
final _reject = find.byKey(AttendanceDetailsPage.rejectKey);
final _reason = find.byKey(AdminReasonFields.reasonKey);
final _note = find.byKey(AdminReasonFields.noteKey);
Finder _card(String id) => find.byKey(AdminAttendancePage.entryKey('a-$id'));

/// Asha's morning shift on Monday, without a check-out.
Map<String, dynamic> _missing() => _record(
  attendanceRecordJson(
    'm',
    _monday,
    'morning',
    checkIn: DateTime.utc(2027, 2, 1, 7, 12, 5),
    arrival: 'late',
    changes: {
      'late_seconds': 725,
      'state': 'missing_checkout',
      'can_check_out': false,
    },
  ),
  'staff-1',
  canResolve: true,
);

/// Bina's evening shift on Sunday, 12 min 5 s longer than scheduled.
Map<String, dynamic> _pending() => _record(
  attendanceRecordJson(
    'e',
    _sunday,
    'evening',
    checkIn: DateTime.utc(2027, 1, 31, 15),
    checkOut: DateTime.utc(2027, 1, 31, 22, 12, 5),
    changes: {
      'within_shift_seconds': 25200,
      'extra_seconds': 725,
      'extra_hours': _extra('pending', 725),
      'revision': 2,
    },
  ),
  'staff-2',
  canDecide: true,
);

Map<String, dynamic> _extra(
  String status,
  int seconds, {
  String? reason,
  String? note,
}) => {
  'status': status,
  'seconds': seconds,
  'decided_at': status == 'approved' || status == 'rejected'
      ? _now.toIso8601String()
      : null,
  'decided_by_id': 'admin-1',
  'decided_by_name': status == 'approved' || status == 'rejected'
      ? 'Sita Karki'
      : null,
  'staff_reason': reason,
  'internal_note': note,
};

Map<String, dynamic> _record(
  Map<String, dynamic> record,
  String staffId, {
  bool canResolve = false,
  bool canDecide = false,
}) => {
  ...record,
  'staff_id': staffId,
  'staff_name': _names[staffId],
  'staff_active': true,
  'can_resolve': canResolve,
  'can_decide_extra_hours': canDecide,
};

const _names = {'staff-1': 'Asha Gurung', 'staff-2': 'Bina Rai'};

Map<String, dynamic> _exception(
  String id, {
  String status = 'approved',
  String? attendanceId,
}) => {
  'id': id,
  'staff_id': 'staff-1',
  'staff_name': 'Asha Gurung',
  'staff_active': true,
  'date': '2027-02-02',
  'starts_at': '2027-02-02T04:15:00.000Z',
  'ends_at': '2027-02-02T06:15:00.000Z',
  'staff_reason': 'Cover the desk.',
  'internal_note': 'Agreed by phone.',
  'status': status,
  'attendance_id': attendanceId,
  'created_by_id': 'admin-1',
  'created_by_name': 'Sita Karki',
  'revoked_by_id': status == 'revoked' ? 'admin-2' : null,
  'revoked_by_name': status == 'revoked' ? 'Gita Thapa' : null,
  'revision': 1,
  'can_revoke': status == 'approved',
};

void main() {
  group('permissions', () {
    test('only admins get the page and its Home card', () {
      expect(
        permissionForRoute(AppRoutes.adminStaffAttendance),
        'review_staff_attendance',
      );
      for (final role in FitNepRole.values) {
        final admin = role == FitNepRole.admin;
        expect(
          AuthorizationService(
            role,
            auditRead: true,
            paymentsVerify: true,
            plansReview: true,
          ).hasPermission('review_staff_attendance'),
          admin,
        );
        expect(
          menusForRole(
            role,
            auditRead: true,
            paymentsVerify: true,
            plansReview: true,
          ).any((item) => item.path == AppRoutes.adminStaffAttendance),
          admin,
          reason: role.name,
        );
      }
    });

    for (final role in FitNepRole.values) {
      testWidgets('the route as ${role.name}', (tester) async {
        final api = _Server();
        await _openRoute(tester, api, role);
        final admin = role == FitNepRole.admin;
        expect(
          find.byType(AdminAttendancePage),
          admin ? findsOneWidget : findsNothing,
        );
        expect(
          api.requests.any((request) => request.contains('attendance')),
          admin,
        );
        if (!admin) {
          expect(
            find.text('You do not have permission to access this feature.'),
            findsOneWidget,
          );
        }
      });
    }
  });

  test('a damaged answer is refused instead of guessed', () {
    final valid = _missing();
    expect(AdminAttendance.fromJson(valid).canResolve, isTrue);
    for (final change in <String, Object?>{
      'can_resolve': null,
      'revision': '1',
      'staff_id': null,
      'check_in_at': '2027-02-01T07:00:00', // No time zone.
    }.entries) {
      expect(
        () => AdminAttendance.fromJson({...valid, change.key: change.value}),
        throwsFormatException,
        reason: change.key,
      );
    }
    expect(
      () => AttendanceException.fromJson({..._exception('x'), 'status': 'odd'}),
      throwsFormatException,
    );
  });

  group('lists', () {
    testWidgets('needs review names who, when and the exact time', (
      tester,
    ) async {
      final api = _Server([_missing(), _pending()]);
      await _open(tester, api);
      expect(api.requests, ['GET admin/staff-attendance/review']);
      expect(find.text('Missing checkouts (1)'), findsOneWidget);
      expect(find.text('Extra time to decide (1)'), findsOneWidget);
      expect(
        _textIn(tester, _card('m')),
        containsAllInOrder([
          'Asha Gurung',
          'Morning shift',
          'Mon, Feb 1 · 7:00 AM – 3:00 PM',
          'Missing checkout',
          'Late',
          '7:12 AM',
          '12 min 5 s',
        ]),
      );
      expect(
        _textIn(tester, _card('e')),
        containsAllInOrder([
          'Bina Rai',
          'Checked out',
          'On time',
          'Extra time pending',
          '3:00 PM',
          '10:12 PM',
          '7 h',
          '12 min 5 s',
          '7 h 12 min 5 s',
        ]),
      );
    });

    testWidgets('all attendance by week, filtered by staff and status', (
      tester,
    ) async {
      final api = _Server([_missing(), _pending()]);
      await _open(tester, api);
      await _tap(
        tester,
        find.byKey(AdminAttendancePage.viewKey(AttendanceView.all)),
      );
      expect(
        api.requests.last,
        'GET admin/staff-attendance 2027-01-31..2027-02-06',
      );
      expect(find.text('Jan 31 – Feb 6, 2027'), findsOneWidget);
      expect(find.text('3 of 3 shown. Times are Nepal time.'), findsOneWidget);
      // A shift nobody checked in to has no record to open.
      final upcoming = tester.widget<FitCard>(
        find.descendant(of: _card('u'), matching: find.byType(FitCard)),
      );
      expect(upcoming.onTap, isNull);

      await _pick(tester, AdminAttendancePage.staffFilterKey, 'Asha Gurung');
      expect(_card('e'), findsNothing);
      expect(_card('m'), findsOneWidget);
      await _pick(tester, AdminAttendancePage.stateFilterKey, 'Checked out');
      expect(find.byKey(const Key('attendance_filter_empty')), findsOneWidget);
      await _pick(tester, AdminAttendancePage.staffFilterKey, 'All staff');
      expect(_card('e'), findsOneWidget);
      // Filtering asks for nothing new.
      expect(api.requests, hasLength(2));

      await _tap(tester, find.byTooltip('Next week'));
      expect(find.byKey(const Key('attendance_all_empty')), findsOneWidget);
      expect(
        api.requests.last,
        'GET admin/staff-attendance 2027-02-07..2027-02-13',
      );
      await _tap(tester, find.byKey(const Key('admin_attendance_this_week')));
      expect(find.text('This week'), findsOneWidget);
    });

    testWidgets('loading, error, empty and no access differ', (tester) async {
      final gate = Completer<void>();
      final api = _Server([])
        ..gate = gate.future
        ..readError = attendanceFailure(503, 'FitNep is not available.');
      await _pump(tester, api);
      await tester.pump();
      expect(find.byType(FitLoadingState), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Could not load the attendance'), findsOneWidget);
      expect(find.byKey(const Key('attendance_review_empty')), findsNothing);

      api.readError = null;
      await _tap(tester, find.byKey(const Key('fit_error_retry')));
      expect(find.byKey(const Key('attendance_review_empty')), findsOneWidget);

      api.readError = attendanceFailure(503, 'FitNep is not available.');
      await _pullDown(tester);
      expect(_snack(tester), 'FitNep is not available.');
      expect(find.byKey(const Key('attendance_review_empty')), findsOneWidget);

      api.readError = attendanceFailure(403, 'No access.');
      await _pullDown(tester);
      expect(find.text('Access denied'), findsOneWidget);
    });
  });

  group('missing checkout', () {
    testWidgets('a verified finish time needs a reason and a confirmation', (
      tester,
    ) async {
      final api = _Server([_missing()]);
      await _open(tester, api);
      await _tap(tester, _card('m'));
      expect(find.byType(AttendanceDetailsPage), findsOneWidget);
      expect(_approve, findsNothing);
      await _tap(tester, _resolve);
      final save = find.byKey(ResolveCheckoutPage.saveKey);
      await _tap(tester, save);
      expect(
        find.text('Choose whether the finish time can be verified.'),
        findsOneWidget,
      );
      expect(find.text('Enter a reason for the staff member.'), findsOneWidget);
      await _tap(
        tester,
        find.byKey(ResolveCheckoutPage.choiceKey(verified: true)),
      );
      await _tap(tester, save);
      expect(find.text('Choose the date.'), findsOneWidget);
      expect(find.text('Choose the time.'), findsOneWidget);
      // The pickers open at the scheduled end, in Nepal time.
      await _pickDateAndTime(tester, 'Finish');
      expect(find.text('Monday, February 1, 2027'), findsOneWidget);
      await tester.enterText(_reason, '  The desk log shows 3 PM. ');
      await tester.enterText(_note, 'Checked by phone.');
      await _tap(tester, save);
      expect(find.text('Save this finish time?'), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(api.bodies, isEmpty);

      await _tap(tester, save);
      await _tap(tester, find.byKey(ResolveCheckoutPage.confirmKey));
      expect(
        api.requests,
        contains('POST admin/staff-attendance/a-m/resolve-checkout'),
      );
      expect(api.bodies, [
        {
          'revision': 1,
          'finish_time': '2027-02-01T09:15:00.000Z', // 3:00 PM in Nepal.
          'staff_reason': 'The desk log shows 3 PM.',
          'internal_note': 'Checked by phone.',
        },
      ]);
      expect(_snack(tester), 'Finish time saved.');
      expect(find.text('Check-out, entered by an admin'), findsOneWidget);
      expect(find.text('Checkout settled by an admin'), findsOneWidget);
      // It can still be corrected.
      expect(find.text('Correct finish time'), findsOneWidget);
      final history = find.byKey(AttendanceDetailsPage.historyKey(2));
      await tester.ensureVisible(history);
      expect(
        _textIn(tester, history),
        containsAllInOrder([
          'Missing checkout settled',
          'Check-out',
          'None → 3:00 PM',
          'Reason, shown to the staff member',
          'The desk log shows 3 PM.',
          'Internal note, admins only',
          'Checked by phone.',
        ]),
      );
      // Back on the list, it no longer waits.
      await _tap(tester, find.byType(BackButton));
      expect(find.byKey(const Key('attendance_review_empty')), findsOneWidget);
    });

    testWidgets('an unverifiable finish closes it without hours', (
      tester,
    ) async {
      final api = _Server([_missing()]);
      await _open(tester, api);
      await _tap(tester, _card('m'));
      await _tap(tester, _resolve);
      await _tap(
        tester,
        find.byKey(ResolveCheckoutPage.choiceKey(verified: false)),
      );
      await tester.enterText(_reason, 'Nobody could confirm it.');
      await _tap(tester, find.byKey(ResolveCheckoutPage.saveKey));
      await _tap(tester, find.byKey(ResolveCheckoutPage.confirmKey));
      expect(api.bodies, [
        {
          'revision': 1,
          'finish_unverified': true,
          'staff_reason': 'Nobody could confirm it.',
        },
      ]);
      expect(find.text('Finish not verified'), findsOneWidget);
      expect(find.text('Total time recorded'), findsNothing);
      expect(find.text('None → Could not be verified'), findsOneWidget);
    });
  });

  group('extra time', () {
    testWidgets('a rejection needs a reason; the admin’s name is shown', (
      tester,
    ) async {
      final api = _Server([_pending()]);
      await _open(tester, api);
      await _tap(tester, _card('e'));
      expect(_resolve, findsNothing);
      await _tap(tester, _reject);
      final save = find.byKey(ExtraTimeDecisionPage.saveKey);
      await _tap(tester, save);
      expect(find.text('Enter a reason for the staff member.'), findsOneWidget);
      expect(find.text('The staff member will see this'), findsOneWidget);
      expect(find.text('Only admins can see this'), findsOneWidget);
      await tester.enterText(_reason, 'Not agreed beforehand.');
      await tester.enterText(_note, 'Second time this week.');
      await _tap(tester, save);
      expect(find.text('Reject 12 min 5 s?'), findsOneWidget);
      await _tap(tester, find.byKey(ExtraTimeDecisionPage.confirmKey));
      expect(api.bodies, [
        {
          'revision': 2,
          'decision': 'reject',
          'staff_reason': 'Not agreed beforehand.',
          'internal_note': 'Second time this week.',
        },
      ]);
      expect(_snack(tester), 'Extra time rejected.');
      expect(_reject, findsNothing);
      expect(find.text('Decided by'), findsOneWidget);
      expect(find.text('Sita Karki'), findsOneWidget);
      expect(
        find.text('Extra time pending → Extra time not approved'),
        findsOneWidget,
      );
    });

    testWidgets('an approval may go without a reason and is sent once', (
      tester,
    ) async {
      final api = _Server([_pending()]);
      await _open(tester, api);
      await _tap(tester, _card('e'));
      await _tap(tester, _approve);
      final gate = Completer<void>();
      api.gate = gate.future;
      await _tap(tester, find.byKey(ExtraTimeDecisionPage.saveKey));
      await tester.tap(find.byKey(ExtraTimeDecisionPage.confirmKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Saving…'), findsOneWidget);
      expect(find.text('Extra time approved.'), findsNothing);
      await tester.tap(
        find.byKey(ExtraTimeDecisionPage.saveKey),
        warnIfMissed: false,
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(api.bodies, [
        {'revision': 2, 'decision': 'approve'},
      ]);
      expect(_snack(tester), 'Extra time approved.');
    });

    Future<void> approve(WidgetTester tester) async {
      await _tap(tester, find.byKey(ExtraTimeDecisionPage.saveKey));
      await _tap(tester, find.byKey(ExtraTimeDecisionPage.confirmKey));
    }

    testWidgets('a lost answer is checked in the history', (tester) async {
      final api = _Server([_pending()])
        ..writeError = attendanceFailure(null, 'No connection.');
      await _open(tester, api);
      await _tap(tester, _card('e'));
      await _tap(tester, _approve);
      await tester.enterText(_reason, 'Thank you.');
      await approve(tester);
      // Nothing arrived: the form stays, with what was written.
      expect(
        find.textContaining('could not confirm this change'),
        findsOneWidget,
      );
      expect(find.text('Thank you.'), findsOneWidget);

      api
        ..writeError = null
        ..loseAnswers = true;
      await approve(tester);
      expect(_snack(tester), 'Extra time approved.');
      expect(api.bodies, hasLength(2));
      expect(_approve, findsNothing);
    });

    testWidgets('another admin’s decision is not taken for one’s own', (
      tester,
    ) async {
      final api = _Server([_pending()]);
      await _open(tester, api);
      await _tap(tester, _card('e'));
      await _tap(tester, _approve);
      api
        ..loseAnswers = true
        ..actor = ('admin-2', 'Gita Thapa');
      await approve(tester);
      expect(
        find.textContaining('could not confirm this change'),
        findsOneWidget,
      );
      // Trying again is refused as outdated, and shows what is saved.
      api.loseAnswers = false;
      await approve(tester);
      expect(
        _snack(tester),
        'This attendance changed. Refresh before continuing.',
      );
      expect(find.byType(ExtraTimeDecisionPage), findsNothing);
      expect(_approve, findsNothing);
      expect(find.textContaining('Gita Thapa (admin)'), findsOneWidget);
    });
  });

  group('exceptions', () {
    Future<_Server> openExceptions(
      WidgetTester tester,
      List<Map<String, dynamic>> exceptions,
    ) async {
      final api = _Server([])..exceptions = exceptions;
      await _open(tester, api);
      await _tap(
        tester,
        find.byKey(AdminAttendancePage.viewKey(AttendanceView.exceptions)),
      );
      return api;
    }

    testWidgets('shows both texts, the admins, and revokes unused ones only', (
      tester,
    ) async {
      final api = await openExceptions(tester, [
        _exception('open'),
        _exception('used', status: 'used', attendanceId: 'a-m'),
        _exception('gone', status: 'revoked'),
      ]);
      expect(
        api.requests.last,
        'GET admin/attendance-exceptions 2027-01-31..2027-02-06',
      );
      expect(
        _textIn(
          tester,
          find.byKey(const ValueKey('attendance_exception_gone')),
        ),
        [
          'AG',
          'Asha Gurung',
          'Tue, Feb 2 · 10:00 AM – 12:00 PM',
          'Revoked',
          'Reason, shown to the staff member',
          'Cover the desk.',
          'Internal note, admins only',
          'Agreed by phone.',
          'Approved by',
          'Sita Karki',
          'Revoked by',
          'Gita Thapa',
        ],
      );
      expect(find.text('Revoke exception'), findsOneWidget);
      expect(find.text('View attendance'), findsOneWidget);

      final revoke = find.byKey(AdminAttendancePage.revokeKey('open'));
      await _tap(tester, revoke);
      await _tap(tester, find.text('Keep exception'));
      expect(api.bodies, isEmpty);
      await _tap(tester, revoke);
      await _tap(
        tester,
        find.byKey(const Key('attendance_exception_revoke_confirm')),
      );
      expect(
        api.requests,
        contains('POST admin/attendance-exceptions/open/revoke'),
      );
      expect(api.bodies, [
        {'revision': 1},
      ]);
      expect(_snack(tester), 'Exception revoked.');
      expect(revoke, findsNothing);
    });

    testWidgets('one used meanwhile shows the server’s reason', (tester) async {
      final api = await openExceptions(tester, [_exception('open')]);
      api
        ..writeError = attendanceFailure(
          409,
          'This exception has already been used, so it cannot be revoked.',
          code: 'exception-used',
        )
        ..exceptions = [_exception('open', status: 'used')];
      await _tap(tester, find.byKey(AdminAttendancePage.revokeKey('open')));
      await _tap(
        tester,
        find.byKey(const Key('attendance_exception_revoke_confirm')),
      );
      expect(
        _snack(tester),
        'This exception has already been used, so it cannot be revoked.',
      );
      expect(find.text('Used'), findsOneWidget);
    });

    testWidgets('adding one checks the fields and never adds it twice', (
      tester,
    ) async {
      final api = await openExceptions(tester, []);
      expect(
        find.byKey(const Key('attendance_exceptions_empty')),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(AdminAttendancePage.addExceptionKey));
      final save = find.byKey(AttendanceExceptionFormPage.saveKey);
      await _tap(tester, save);
      expect(find.text('Choose a staff member.'), findsOneWidget);
      expect(find.text('Choose the date.'), findsNWidgets(2));
      expect(find.text('Enter a reason for the staff member.'), findsOneWidget);
      await _pick(tester, AttendanceExceptionFormPage.staffKey, 'Bina Rai');
      await _pickDateAndTime(tester, 'Start', day: '2'); // 9:00 AM.
      await _pickDateAndTime(tester, 'End'); // Same day, 5:00 PM.
      await tester.enterText(_reason, 'Cover the desk.');
      api.loseAnswers = true;
      await _tap(tester, save);
      expect(
        find.textContaining('could not confirm this change'),
        findsOneWidget,
      );
      api.loseAnswers = false;
      await _tap(tester, save);
      expect(api.bodies, hasLength(2));
      expect(api.bodies.first, api.bodies.last); // The same request ID.
      expect(api.bodies.last..remove('request_id'), {
        'staff_id': 'staff-2',
        'starts_at': '2027-02-02T03:15:00.000Z',
        'ends_at': '2027-02-02T11:15:00.000Z',
        'staff_reason': 'Cover the desk.',
      });
      expect(_snack(tester), 'Exception added for Bina Rai.');
      expect(find.text('Approved'), findsOneWidget);
    });

    testWidgets('the server’s refusal stays on the form', (tester) async {
      final api = await openExceptions(tester, []);
      await _tap(tester, find.byKey(AdminAttendancePage.addExceptionKey));
      await _pick(tester, AttendanceExceptionFormPage.staffKey, 'Bina Rai');
      await _pickDateAndTime(tester, 'Start');
      await _pickDateAndTime(tester, 'End');
      await tester.enterText(_reason, 'Cover the desk.');
      const message =
          'This time overlaps a shift or another exception for '
          'this staff member.';
      api.writeError = attendanceFailure(
        409,
        message,
        code: 'attendance-exception-overlap',
      );
      await _tap(tester, find.byKey(AttendanceExceptionFormPage.saveKey));
      expect(find.text(message), findsOneWidget);
      expect(find.byType(AttendanceExceptionFormPage), findsOneWidget);
      expect(find.text('Cover the desk.'), findsOneWidget);
    });

    testWidgets('a used exception’s record shows why it was approved', (
      tester,
    ) async {
      final api =
          await openExceptions(tester, [
              {
                ..._exception('x', status: 'used', attendanceId: 'a-x'),
                'date': '2027-02-01',
              },
            ])
            ..records = [
              {
                ..._missing(),
                'id': 'a-x',
                'shift_id': null,
                'exception_id': 'x',
                'shift_type': null,
              },
            ];
      await _tap(tester, find.text('View attendance'));
      expect(
        api.requests.last,
        'GET admin/attendance-exceptions 2027-02-01..2027-02-01',
      );
      expect(find.text('Agreed by phone.'), findsOneWidget);
    });
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('320 px at 2x text, ${mode.name}', (tester) async {
      final api = _Server([_missing(), _pending()])
        ..exceptions = [_exception('open'), _exception('r', status: 'revoked')];
      await _open(tester, api, mode: mode, textScale: 2);
      Future<void> check(String what) async {
        expect(tester.takeException(), isNull, reason: what);
        await tester.fling(
          find.byType(Scrollable).hitTestable().first,
          const Offset(0, -4000),
          4000,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$what scrolled');
      }

      for (final view in AttendanceView.values) {
        final chip = find.byKey(AdminAttendancePage.viewKey(view));
        await tester.scrollUntilVisible(
          chip,
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        await _tap(tester, chip);
        await check(view.name);
      }
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      final entries = [
        for (final record in [_missing(), _pending()])
          AdminAttendanceEntry.fromRecord(record),
      ];
      for (final page in [
        const AttendanceDetailsPage(attendanceId: 'a-m'),
        const AttendanceDetailsPage(attendanceId: 'a-e'),
        ResolveCheckoutPage(entry: entries.first),
        ExtraTimeDecisionPage(entry: entries.last, approve: false),
        const AttendanceExceptionFormPage(),
      ]) {
        unawaited(navigator.push(MaterialPageRoute(builder: (_) => page)));
        await tester.pumpAndSettle();
        await check('$page');
        navigator.pop();
        await tester.pumpAndSettle();
      }
    });
  }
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

/// Chooses [label] in a dropdown.
Future<void> _pick(WidgetTester tester, Key field, String label) async {
  await _tap(tester, find.byKey(field));
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// Accepts what the pickers suggest, or another [day] of that month.
Future<void> _pickDateAndTime(
  WidgetTester tester,
  String label, {
  String? day,
}) async {
  await _tap(tester, find.widgetWithText(TextFormField, '$label date'));
  if (day != null) {
    await tester.tap(find.text(day));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  await _tap(tester, find.widgetWithText(TextFormField, '$label time'));
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

Future<void> _pullDown(WidgetTester tester) async {
  await tester.fling(find.byType(FitPageList), const Offset(0, 400), 1000);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  _Server api, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  tester.view.physicalSize = textScale == 1
      ? const Size(420, 2400)
      : const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await _pump(tester, api, mode: mode, textScale: textScale);
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester,
  _Server api, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) => tester.pumpWidget(
  ProviderScope(
    retry: (_, _) => null,
    overrides: [
      authorizationRepositoryProvider.overrideWithValue(api),
      accountSessionProvider.overrideWithValue(AsyncData(adminAccount())),
      teamScheduleClockProvider.overrideWithValue(() => _now),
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
      home: const AdminAttendancePage(),
    ),
  ),
);

/// Opens the real route, behind its access gate, as [role].
Future<void> _openRoute(
  WidgetTester tester,
  _Server api,
  FitNepRole role,
) async {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: 'user-1',
          role: role,
          auditRead: true,
          paymentsVerify: true,
          plansReview: true,
        ),
      ),
      accountSessionProvider.overrideWith(
        (ref) => Stream<FitNepAccount?>.value(adminAccount(role)),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
      teamScheduleClockProvider.overrideWithValue(() => _now),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider)
    ..go(AppRoutes.adminStaffAttendance);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// Answers the admin attendance routes like the server, from what it holds.
class _Server extends Fake implements AuthorizationRepository {
  _Server([this.records = const []]);

  List<Map<String, dynamic>> records;
  List<Map<String, dynamic>> exceptions = [];
  final _history = <String, List<Map<String, dynamic>>>{};

  Object? readError;
  Object? writeError;

  /// Saves, but the answer never arrives.
  bool loseAnswers = false;
  Future<void>? gate;

  /// Who the server says made a change.
  (String, String) actor = ('admin-1', 'Sita Karki');

  final requests = <String>[];
  final bodies = <Map<String, dynamic>>[];

  static const _values = [
    'check_out_at',
    'finish_unverified',
    'early_seconds',
    'actual_seconds',
    'within_shift_seconds',
    'extra_seconds',
    'left_early_seconds',
    'extra_hours',
  ];

  List<Map<String, dynamic>> _historyOf(Map<String, dynamic> record) =>
      _history.putIfAbsent(
        record['id'] as String,
        () => [
          {
            'revision': record['revision'],
            'action': 'checked_in',
            'at': record['check_in_at'],
            'actor_id': record['staff_id'],
            'actor_name': record['staff_name'],
            'actor_role': 'staff',
            'staff_reason': null,
            'internal_note': null,
            'before': null,
            'after': {for (final key in _values) key: record[key]},
          },
        ],
      );

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => [
    for (final MapEntry(:key, :value) in _names.entries)
      AdminApi.account('staff', id: key, name: value),
  ];

  @override
  Future<void> checkPermission(String permission) async =>
      throw const AuthorizationFailure(
        'You do not have permission to access this feature.',
      );

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    final range = query == null ? '' : ' ${query['from']}..${query['to']}';
    requests.add('$method $path$range');
    if (!path.contains('attendance')) return {};
    if (method == 'POST') bodies.add({...data!});
    await gate;
    if (method == 'GET') {
      if (readError case final error?) throw error;
      return _read(path, query);
    }
    if (writeError case final error?) throw error;
    final answer = _write(path, data!);
    if (loseAnswers) throw attendanceFailure(null, 'No connection.');
    return answer;
  }

  Map<String, dynamic> _read(String path, Map<String, dynamic>? query) {
    if (path.endsWith('/review')) {
      return {
        'now': _now.toIso8601String(),
        'missing_checkouts': [
          for (final record in records)
            if (record['state'] == 'missing_checkout') record,
        ],
        'extra_hours_pending': [
          for (final record in records)
            if (record['can_decide_extra_hours'] == true) record,
        ],
      };
    }
    if (path.endsWith('/history')) {
      final record = records.firstWhere(
        (record) => record['id'] == path.split('/')[2],
      );
      return {'attendance': record, 'history': _historyOf(record)};
    }
    bool inRange(Map<String, dynamic> row) =>
        (row['date'] as String).compareTo(query!['from'] as String) >= 0 &&
        (row['date'] as String).compareTo(query['to'] as String) <= 0;
    if (path == 'admin/attendance-exceptions') {
      return {...query!, 'exceptions': exceptions.where(inRange).toList()};
    }
    Map<String, dynamic> row(
      Map<String, dynamic> item,
      String staffId,
      Map<String, dynamic>? attendance,
    ) => {
      ...item,
      'staff_id': staffId,
      'staff_name': _names[staffId],
      'staff_active': true,
      'internal_note': null,
      'attendance': attendance,
    }..remove('can_check_in');
    return {
      ...query!,
      'now': _now.toIso8601String(),
      'items': [
        for (final record in records)
          row(
            attendanceItemJson(
              (record['id'] as String).substring(2),
              DateTime.parse('${record['date']}T00:00:00Z'),
              record['shift_type'] as String,
              attendance: record,
            ),
            record['staff_id'] as String,
            record,
          ),
        row(
          attendanceItemJson('u', DateTime.utc(2027, 2, 3), 'night'),
          'staff-1',
          null,
        ),
      ].where(inRange).toList(),
    };
  }

  Map<String, dynamic> _write(String path, Map<String, dynamic> data) {
    final parts = path.split('/');
    if (path == 'admin/attendance-exceptions') {
      final id = 'e-${data['request_id']}';
      final saved = {
        ..._exception(id),
        'staff_id': data['staff_id'],
        'staff_name': _names[data['staff_id']],
        'starts_at': data['starts_at'],
        'ends_at': data['ends_at'],
        'staff_reason': data['staff_reason'],
        'internal_note': data['internal_note'],
      };
      if (!exceptions.any((row) => row['id'] == id)) {
        exceptions = [...exceptions, saved];
      }
      return {'exception': saved};
    }
    if (path.endsWith('/revoke')) {
      exceptions = [
        for (final row in exceptions)
          row['id'] == parts[2]
              ? {..._exception(parts[2], status: 'revoked'), 'revision': 2}
              : row,
      ];
      return {
        'exception': exceptions.firstWhere((row) => row['id'] == parts[2]),
      };
    }
    final old = records.firstWhere((record) => record['id'] == parts[2]);
    if (old['revision'] != data['revision']) {
      throw attendanceFailure(
        409,
        'This attendance changed. Refresh before continuing.',
        code: 'attendance-changed',
      );
    }
    final (reason, note) = (
      data['staff_reason'] as String?,
      data['internal_note'] as String?,
    );
    final history = _historyOf(old);
    final resolving = path.endsWith('/resolve-checkout');
    final Map<String, dynamic> change;
    if (resolving) {
      final finish = data['finish_time'] as String?;
      final seconds = finish == null
          ? null
          : DateTime.parse(finish)
                .difference(DateTime.parse(old['check_in_at'] as String))
                .inSeconds;
      change = {
        'check_out_at': finish,
        'check_out_source': 'admin',
        'finish_unverified': finish == null,
        'actual_seconds': seconds,
        'within_shift_seconds': seconds,
        'extra_seconds': finish == null ? null : 0,
        'left_early_seconds': finish == null ? null : 0,
        'extra_hours': _extra('none', 0),
        'resolution': {
          'at': _now.toIso8601String(),
          'by_id': actor.$1,
          'by_name': actor.$2,
          'staff_reason': reason,
          'internal_note': note,
        },
        'state': finish == null ? 'finish_unverified' : 'checked_out',
      };
    } else {
      change = {
        'extra_hours': {
          ..._extra(
            data['decision'] == 'approve' ? 'approved' : 'rejected',
            old['extra_seconds'] as int,
            reason: reason,
            note: note,
          ),
          'decided_by_name': actor.$2,
        },
        'can_decide_extra_hours': false,
      };
    }
    final revision = (old['revision'] as int) + 1;
    final saved = {...old, ...change, 'revision': revision};
    records = [
      for (final record in records) record['id'] == old['id'] ? saved : record,
    ];
    history.add({
      'revision': revision,
      'action': resolving
          ? 'checkout_resolved'
          : data['decision'] == 'approve'
          ? 'extra_hours_approved'
          : 'extra_hours_rejected',
      'at': _now.toIso8601String(),
      'actor_id': actor.$1,
      'actor_name': actor.$2,
      'actor_role': 'admin',
      'staff_reason': reason,
      'internal_note': note,
      'before': {
        for (final key in _values)
          if (change.containsKey(key)) key: old[key],
      },
      'after': {
        for (final key in _values)
          if (change.containsKey(key)) key: change[key],
      },
    });
    return {'attendance': saved};
  }
}
