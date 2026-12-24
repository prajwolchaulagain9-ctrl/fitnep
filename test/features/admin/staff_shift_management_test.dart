import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/staff/admin_staff_shift.dart';
import 'package:fitnep/model/staff/staff_shift.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/admin/pages/staff_shift_form_page.dart';
import 'package:fitnep/view/admin/pages/staff_shift_management_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/role_menu.dart';
import 'package:fitnep/view/staff/widgets/team_schedule_day.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/staff/team_schedule_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/team_schedule.dart';
import '../dietitian/dietitian_fakes.dart' show NoNotifications;
import 'admin_fakes.dart';

// January 31, 2027 is a Sunday. Fictional names only.
final _monday = DateTime.utc(2027, 2);
final _tuesday = DateTime.utc(2027, 2, 2);

/// Monday, February 1, 8:00 AM in Nepal: Monday's morning shift has started.
final _mondayMorning = DateTime.utc(2027, 2, 1, 2, 15);

final _add = find.byKey(StaffShiftManagementPage.addKey);
final _save = find.byKey(StaffShiftFormPage.saveKey);
final _staffField = find.byKey(StaffShiftFormPage.staffKey);

void main() {
  group('parsing', () {
    test('reads what an admin needs to change a shift', () {
      final shift = AdminStaffShift.fromJson(
        _Server.shift('s1', 'staff-1', _tuesday, 'night', revision: 3),
      );
      expect(shift.staffId, 'staff-1');
      expect(shift.staffName, 'Asha Gurung');
      expect(shift.date, _tuesday);
      expect(shift.type, StaffShiftType.night);
      expect(shift.revision, 3);
      expect(shift.canChange, isTrue);
      expect(shift.isOwn, isFalse);
    });

    test('refuses a shift without its revision or permission to change', () {
      final valid = _Server.shift('s1', 'staff-1', _tuesday, 'night');
      for (final field in [
        'staff_id',
        'staff_active',
        'revision',
        'can_change',
        'starts_at',
      ]) {
        expect(
          () => AdminStaffShift.fromJson({...valid, field: null}),
          throwsFormatException,
          reason: field,
        );
      }
    });
  });

  group('permissions', () {
    test('only admins get the page', () {
      expect(
        permissionForRoute(AppRoutes.adminStaffShifts),
        'manage_staff_shifts',
      );
      for (final role in FitNepRole.values) {
        // Extra staff grants do not open it either.
        final authorization = AuthorizationService(
          role,
          auditRead: true,
          paymentsVerify: true,
          plansReview: true,
        );
        final admin = role == FitNepRole.admin;
        expect(authorization.hasPermission('manage_staff_shifts'), admin);
        expect(
          menusForRole(
            role,
            auditRead: true,
            paymentsVerify: true,
            plansReview: true,
          ).any((item) => item.path == AppRoutes.adminStaffShifts),
          admin,
          reason: role.name,
        );
      }
    });

    for (final role in [
      FitNepRole.staff,
      FitNepRole.dietitian,
      FitNepRole.client,
    ]) {
      testWidgets('${role.name} is refused and nothing is requested', (
        tester,
      ) async {
        final api = _Server();
        await _openRoute(tester, api, role);
        expect(find.byType(StaffShiftManagementPage), findsNothing);
        expect(
          find.text('You do not have permission to access this feature.'),
          findsOneWidget,
        );
        expect(api.requests.where((r) => r.contains('staff-shifts')), isEmpty);
      });
    }

    testWidgets('an admin opens it without the tab bar', (tester) async {
      final api = _Server();
      await _openRoute(tester, api, FitNepRole.admin);
      expect(find.byType(StaffShiftManagementPage), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Staff shifts'), findsOneWidget);
    });

    testWidgets('access refused by the server hides the schedule and Add', (
      tester,
    ) async {
      final api = _Server()..readError = _failure(403, 'No access.');
      await _open(tester, api);
      expect(find.text('Access denied'), findsOneWidget);
      expect(_add, findsNothing);
    });
  });

  group('schedule', () {
    testWidgets('shows names, types, times and which days have shifts', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final api = _Server([
        _Server.shift('m', 'staff-1', _monday, 'morning', canChange: false),
        _Server.shift('e', 'staff-2', _monday, 'evening'),
        _Server.shift('t', 'staff-2', _tuesday, 'night'),
      ]);
      await _open(tester, api);
      expect(find.text('Jan 31 – Feb 6, 2027'), findsOneWidget);
      expect(find.text('Monday, February 1'), findsOneWidget);
      expect(find.text('3 shifts in this week'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Tuesday, February 2, has shifts'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Wednesday, February 3'), findsOneWidget);
      expect(find.text('Asha Gurung'), findsOneWidget);
      expect(find.text('Morning'), findsOneWidget);
      expect(find.textContaining('7:00'), findsWidgets);
      expect(find.text('Bina Rai'), findsOneWidget);
      // A read-only tag for staff has no place here.
      expect(find.text('Your shift'), findsNothing);
      expect(api.requests, ['GET admin/staff-shifts 2027-01-30..2027-02-06']);
      semantics.dispose();
    });

    testWidgets('only shifts the server allows can be changed', (tester) async {
      await _open(
        tester,
        _Server([
          _Server.shift('m', 'staff-1', _monday, 'morning', canChange: false),
          _Server.shift('e', 'staff-2', _monday, 'evening'),
          _Server.shift('x', 'gone', _monday, 'evening', active: false),
        ]),
      );
      expect(find.byKey(StaffShiftManagementPage.menuKey('m')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('admin_shift_m')),
          matching: find.text('Started, so it can’t be changed'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(StaffShiftManagementPage.menuKey('e')), findsOneWidget);
      // Someone who can no longer work is pointed out, so they get replaced.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('admin_shift_x')),
          matching: find.text('Inactive account'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('empty, loading, error and retry', (tester) async {
      final gate = Completer<void>();
      final api = _Server()
        ..gate = gate.future
        ..readError = _failure(null, 'FitNep could not be reached.');
      await _pump(tester, api);
      expect(find.byType(FitLoadingState), findsOneWidget);
      expect(_add, findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('FitNep could not be reached.'), findsOneWidget);
      expect(find.byKey(TeamScheduleDay.emptyKey), findsNothing);
      expect(_add, findsNothing);

      api.readError = null;
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(TeamScheduleDay.emptyKey), findsOneWidget);
      expect(_add, findsOneWidget);
    });
  });

  group('add', () {
    testWidgets('adds a shift for an active staff member', (tester) async {
      final api = _Server();
      await _open(tester, api);
      await _openForm(tester);
      expect(api.requests.last, 'ALL admin/users staff');
      expect(_dateText(tester), 'Monday, February 1, 2027');

      // Only active staff can be chosen, by name.
      await tester.tap(_staffField);
      await tester.pumpAndSettle();
      expect(find.text('Asha Gurung'), findsWidgets);
      expect(find.text('Bina Rai'), findsWidgets);
      expect(find.text('Chandra Inactive'), findsNothing);
      expect(find.text('Dt. Pratik Ojha'), findsNothing);
      await tester.tap(find.text('Bina Rai').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(_type(StaffShiftType.night)));
      await tester.pumpAndSettle();
      expect(find.textContaining(' the next day (Nepal time)'), findsOneWidget);
      await _pickDay(tester, '2');
      await _tapSave(tester);

      // The page shows the new shift's day, as read from the server.
      expect(find.byType(StaffShiftFormPage), findsNothing);
      expect(find.text('Shift added for Bina Rai.'), findsOneWidget);
      expect(find.text('Tuesday, February 2'), findsOneWidget);
      expect(find.text('Bina Rai'), findsOneWidget);
      final body = api.bodies.single;
      expect(body['request_id'], matches(RegExp(r'^[A-Za-z0-9_-]{1,128}$')));
      expect(body..remove('request_id'), {
        'staff_id': 'staff-2',
        'date': '2027-02-02',
        'shift_type': 'night',
      });
      expect(api.requests.last, startsWith('GET admin/staff-shifts'));
    });

    testWidgets('asks for a staff member and a shift before sending', (
      tester,
    ) async {
      final api = _Server();
      await _open(tester, api);
      await _openForm(tester);
      await _tapSave(tester);
      expect(find.text('Choose a staff member.'), findsOneWidget);
      expect(
        find.text('Choose the morning, evening or night shift.'),
        findsOneWidget,
      );
      expect(api.bodies, isEmpty);
    });

    testWidgets('shows the server’s reason and keeps the form', (tester) async {
      final api = _Server();
      await _open(tester, api);
      await _openForm(tester);
      await _fill(tester);
      for (final (status, code, message) in [
        (
          409,
          'shift-duplicate',
          'This staff member already has this shift on that date.',
        ),
        (
          409,
          'shift-ended',
          'This shift is already over. Choose a later shift.',
        ),
        (400, null, 'Choose an active staff account.'),
        (403, null, 'You do not have permission to access this feature.'),
      ]) {
        api.writeError = _failure(status, message, code: code);
        await _tapSave(tester);
        expect(find.text(message), findsOneWidget);
        expect(find.byType(StaffShiftFormPage), findsOneWidget);
        expect(find.textContaining('Shift added'), findsNothing);
      }
    });

    testWidgets('a second shift that day needs the admin’s confirmation', (
      tester,
    ) async {
      final api = _Server()..askSecondShift = true;
      await _open(tester, api);
      await _openForm(tester);
      await _fill(tester);
      await _tapSave(tester);
      // The server’s question is shown; declining sends nothing more.
      expect(find.text('Add a second shift?'), findsOneWidget);
      expect(
        find.textContaining('already has a shift on that date'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.bodies, hasLength(1));
      expect(find.byType(StaffShiftFormPage), findsOneWidget);
      expect(find.textContaining('Shift added'), findsNothing);

      // Confirming repeats the same request once, with the confirmation.
      await _tapSave(tester);
      await tester.tap(find.byKey(StaffShiftFormPage.confirmSecondShiftKey));
      await tester.pumpAndSettle();
      expect(api.bodies, hasLength(3));
      expect(api.bodies[0].containsKey('confirm_second_shift'), isFalse);
      expect(api.bodies[1].containsKey('confirm_second_shift'), isFalse);
      expect(api.bodies[2]['confirm_second_shift'], isTrue);
      expect(api.bodies[2]['request_id'], api.bodies[0]['request_id']);
      expect(find.textContaining('Shift added'), findsOneWidget);
    });

    testWidgets('an unclear answer is not success, and is safe to repeat', (
      tester,
    ) async {
      final api = _Server();
      await _open(tester, api);
      await _openForm(tester);
      await _fill(tester);
      api.writeError = _failure(503, 'FitNep is not available.');
      await _tapSave(tester);
      expect(
        find.textContaining('FitNep could not confirm this change.'),
        findsOneWidget,
      );
      expect(find.textContaining('Shift added'), findsNothing);
      // Nothing is sent again by itself.
      await tester.pump(const Duration(seconds: 30));
      expect(api.bodies, hasLength(1));

      await _tapSave(tester);
      expect(api.bodies[1]['request_id'], api.bodies[0]['request_id']);
      // A different shift is a new request.
      await tester.tap(find.byKey(_type(StaffShiftType.evening)));
      await tester.pumpAndSettle();
      api.writeError = null;
      await _tapSave(tester);
      expect(api.bodies[2]['request_id'], isNot(api.bodies[0]['request_id']));
      expect(find.textContaining('Shift added'), findsOneWidget);
    });

    testWidgets('an unreadable answer is not success', (tester) async {
      final api = _Server();
      await _open(tester, api);
      await _openForm(tester);
      await _fill(tester);
      api.brokenAnswer = true;
      await _tapSave(tester);
      expect(
        find.textContaining('FitNep could not confirm this change.'),
        findsOneWidget,
      );
    });

    testWidgets('saves once and cannot be left while saving', (tester) async {
      final api = _Server();
      await _open(tester, api);
      await _openForm(tester);
      await _fill(tester);
      final gate = Completer<void>();
      api.gate = gate.future;
      await tester.ensureVisible(_save);
      await tester.tap(_save);
      await tester.tap(_save);
      await tester.pump();
      expect(find.text('Saving…'), findsOneWidget);
      await tester.tap(_save, warnIfMissed: false);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.close_rounded),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(api.bodies, hasLength(1));
      expect(find.byType(StaffShiftFormPage), findsNothing);
    });

    testWidgets('a saved shift is reported even if the refresh fails', (
      tester,
    ) async {
      final api = _Server();
      await _open(tester, api);
      await _openForm(tester);
      await _fill(tester);
      api.readError = _failure(503, 'FitNep is not available.');
      await _tapSave(tester);
      expect(
        find.textContaining(
          'Shift added for Asha Gurung. The schedule could not be refreshed.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('staff that cannot be loaded, or no staff at all', (
      tester,
    ) async {
      final api = _Server()..staffError = _failure(null, 'No connection.');
      await _open(tester, api);
      await _openForm(tester);
      expect(find.text('Could not load staff'), findsOneWidget);
      expect(_save, findsNothing);
      api
        ..staffError = null
        ..staff = const [];
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(find.text('No active staff'), findsOneWidget);
      expect(_save, findsNothing);
    });

    testWidgets('two people with one name are told apart', (tester) async {
      final api = _Server()
        ..staff = [
          AdminApi.account('staff', id: 'staff-1', name: 'Asha Gurung'),
          AdminApi.account('staff', id: 'staff-9', name: 'Asha Gurung'),
        ];
      await _open(tester, api);
      await _openForm(tester);
      await tester.tap(_staffField);
      await tester.pumpAndSettle();
      expect(find.text('Asha Gurung (staff.9@example.test)'), findsWidgets);
    });
  });

  group('edit', () {
    testWidgets('sends the changed shift with its revision', (tester) async {
      final api = _Server([
        _Server.shift('e', 'staff-2', _monday, 'evening', revision: 4),
      ]);
      await _open(tester, api);
      await _choose(tester, 'e', 'Edit shift');
      expect(find.widgetWithText(AppBar, 'Edit shift'), findsOneWidget);
      expect(find.text('Bina Rai'), findsOneWidget);
      expect(_dateText(tester), 'Monday, February 1, 2027');
      await tester.tap(find.byKey(_type(StaffShiftType.night)));
      await tester.pumpAndSettle();
      await _tapSave(tester);
      expect(api.requests, contains('PATCH admin/staff-shifts/e'));
      expect(api.bodies.single, {
        'staff_id': 'staff-2',
        'date': '2027-02-01',
        'shift_type': 'night',
        'revision': 4,
      });
      expect(find.text('Shift changed for Bina Rai.'), findsOneWidget);
    });

    testWidgets('a move onto a second shift that day is confirmed first', (
      tester,
    ) async {
      final api = _Server([
        _Server.shift('e', 'staff-2', _monday, 'evening', revision: 4),
      ])..askSecondShift = true;
      await _open(tester, api);
      await _choose(tester, 'e', 'Edit shift');
      await tester.tap(find.byKey(_type(StaffShiftType.night)));
      await tester.pumpAndSettle();
      await _tapSave(tester);
      await tester.tap(find.byKey(StaffShiftFormPage.confirmSecondShiftKey));
      await tester.pumpAndSettle();
      expect(api.bodies.last, {
        'staff_id': 'staff-2',
        'date': '2027-02-01',
        'shift_type': 'night',
        'revision': 4,
        'confirm_second_shift': true,
      });
      expect(find.text('Shift changed for Bina Rai.'), findsOneWidget);
    });

    testWidgets('nothing is sent when nothing changed', (tester) async {
      final api = _Server([_Server.shift('e', 'staff-2', _monday, 'evening')]);
      await _open(tester, api);
      await _choose(tester, 'e', 'Edit shift');
      await _tapSave(tester);
      expect(find.byType(StaffShiftFormPage), findsNothing);
      expect(api.bodies, isEmpty);
    });

    testWidgets('a duplicate keeps the form open', (tester) async {
      final api = _Server([_Server.shift('e', 'staff-2', _monday, 'evening')]);
      await _open(tester, api);
      await _choose(tester, 'e', 'Edit shift');
      await tester.tap(find.byKey(_type(StaffShiftType.night)));
      await tester.pumpAndSettle();
      const message = 'This staff member already has this shift on that date.';
      api.writeError = _failure(409, message, code: 'shift-duplicate');
      await _tapSave(tester);
      expect(find.text(message), findsOneWidget);
      expect(find.byType(StaffShiftFormPage), findsOneWidget);
    });

    for (final (code, message) in [
      ('shift-changed', 'This shift changed. Refresh before continuing.'),
      (
        'shift-started',
        'This shift has already started, so it can no longer be changed or '
            'removed.',
      ),
      ('shift-cancelled', 'This shift was removed. Refresh the schedule.'),
      (
        'attendance-started',
        'This staff member has checked in to this shift, so it can no longer '
            'be changed or removed.',
      ),
    ]) {
      testWidgets('$code closes the form and reads the schedule again', (
        tester,
      ) async {
        final api = _Server([
          _Server.shift('e', 'staff-2', _monday, 'evening'),
        ]);
        await _open(tester, api);
        await _choose(tester, 'e', 'Edit shift');
        await tester.tap(find.byKey(_type(StaffShiftType.night)));
        await tester.pumpAndSettle();
        api
          ..writeError = _failure(409, message, code: code)
          ..shifts = [
            _Server.shift('e', 'staff-1', _monday, 'evening', canChange: false),
          ];
        await _tapSave(tester);
        expect(find.byType(StaffShiftFormPage), findsNothing);
        expect(find.text(message), findsOneWidget);
        expect(find.text('Asha Gurung'), findsOneWidget);
        expect(find.text('Bina Rai'), findsNothing);
        expect(find.byKey(StaffShiftManagementPage.menuKey('e')), findsNothing);
      });
    }

    testWidgets('someone who left must be replaced', (tester) async {
      final api = _Server([
        _Server.shift('x', 'gone', _monday, 'evening', active: false),
      ]);
      await _open(tester, api);
      await _choose(tester, 'x', 'Edit shift');
      expect(
        find.textContaining('no longer has an active staff account'),
        findsOneWidget,
      );
      await _tapSave(tester);
      expect(find.text('Choose a staff member.'), findsOneWidget);
      expect(api.bodies, isEmpty);
    });
  });

  group('cancel', () {
    testWidgets('asks first, then cancels with the revision', (tester) async {
      final api = _Server([
        _Server.shift('e', 'staff-2', _monday, 'evening', revision: 2),
      ]);
      await _open(tester, api);
      await _choose(tester, 'e', 'Cancel shift');
      expect(
        find.textContaining('Bina Rai, Evening, Monday, February 1.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep shift'));
      await tester.pumpAndSettle();
      expect(api.bodies, isEmpty);
      expect(find.text('Bina Rai'), findsOneWidget);

      await _choose(tester, 'e', 'Cancel shift');
      await tester.tap(find.widgetWithText(FilledButton, 'Cancel shift'));
      await tester.pumpAndSettle();
      expect(api.requests, contains('POST admin/staff-shifts/e/cancel'));
      expect(api.bodies.single, {'revision': 2});
      expect(find.text('Shift cancelled.'), findsOneWidget);
      expect(find.text('Bina Rai'), findsNothing);
    });

    testWidgets('a refused cancel keeps the shift and says why', (
      tester,
    ) async {
      final api = _Server([_Server.shift('e', 'staff-2', _monday, 'evening')]);
      await _open(tester, api);
      const message =
          'This shift has already started, so it can no longer be changed or '
          'removed.';
      api.writeError = _failure(409, message, code: 'shift-started');
      await _choose(tester, 'e', 'Cancel shift');
      await tester.tap(find.widgetWithText(FilledButton, 'Cancel shift'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(find.text('Shift cancelled.'), findsNothing);
      expect(find.text('Bina Rai'), findsOneWidget);
    });
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('320 px at 2x text, ${mode.name}', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _Server([
        _Server.shift('m', 'staff-1', _monday, 'morning', canChange: false),
        _Server.shift('x', 'gone', _monday, 'evening', active: false),
      ]);
      await _open(tester, api, mode: mode, textScale: 2);
      expect(tester.takeException(), isNull);
      final menu = find.byKey(StaffShiftManagementPage.menuKey('x'));
      await tester.scrollUntilVisible(
        menu,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      // Centred, so neither the app bar nor the Add button covers it.
      await Scrollable.ensureVisible(tester.element(menu), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit shift'));
      await tester.pumpAndSettle();
      // The whole date is readable: it wraps instead of being cut off.
      expect(
        tester.getSize(find.byKey(StaffShiftFormPage.dateKey)).height,
        greaterThan(tester.getSize(_staffField).height),
      );
      await _tapSave(tester);
      expect(find.text('Choose a staff member.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Key _type(StaffShiftType type) => StaffShiftFormPage.typeKey(type);

String _dateText(WidgetTester tester) => tester
    .widget<EditableText>(
      find.descendant(
        of: find.byKey(StaffShiftFormPage.dateKey),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

Future<void> _openForm(WidgetTester tester) async {
  await tester.tap(_add);
  await tester.pumpAndSettle();
  expect(find.byType(StaffShiftFormPage), findsOneWidget);
}

/// Asha Gurung, the suggested day, night.
Future<void> _fill(WidgetTester tester) async {
  await tester.tap(_staffField);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Asha Gurung').last);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_type(StaffShiftType.night)));
  await tester.pumpAndSettle();
}

Future<void> _pickDay(WidgetTester tester, String day) async {
  await tester.tap(find.byKey(StaffShiftFormPage.dateKey));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.text(day),
    ),
  );
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

Future<void> _tapSave(WidgetTester tester) async {
  await tester.ensureVisible(_save);
  await tester.pumpAndSettle();
  await tester.tap(_save);
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String id, String action) async {
  final menu = find.byKey(StaffShiftManagementPage.menuKey(id));
  await tester.ensureVisible(menu);
  await tester.pumpAndSettle();
  await tester.tap(menu);
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

AuthorizationRequestFailure _failure(
  int? status,
  String message, {
  String? code,
}) => AuthorizationRequestFailure(
  message,
  host: 'api.example.test',
  type: status == null
      ? DioExceptionType.connectionError
      : DioExceptionType.badResponse,
  statusCode: status,
  apiCode: code,
);

/// Tall enough to show a whole day.
void _tallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _open(
  WidgetTester tester,
  _Server api, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  if (textScale == 1) _tallPhone(tester);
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
      teamScheduleClockProvider.overrideWithValue(() => _mondayMorning),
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
      home: const StaffShiftManagementPage(),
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
      teamScheduleClockProvider.overrideWithValue(() => _mondayMorning),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider)
    ..go(AppRoutes.adminStaffShifts);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// Answers the shift routes like the server, from the shifts it holds.
class _Server extends Fake implements AuthorizationRepository {
  _Server([List<Map<String, dynamic>>? shifts]) : shifts = [...?shifts];

  static const _names = {
    'staff-1': 'Asha Gurung',
    'staff-2': 'Bina Rai',
    'gone': 'Chandra Inactive',
  };

  static Map<String, dynamic> shift(
    String id,
    String staffId,
    DateTime date,
    String type, {
    int revision = 1,
    bool canChange = true,
    bool active = true,
  }) => {
    ...teamShiftJson(id, _names[staffId]!, date, type),
    'staff_id': staffId,
    'staff_active': active,
    'status': 'scheduled',
    'revision': revision,
    'can_change': canChange,
  }..remove('is_own');

  List<Map<String, dynamic>> shifts;
  List<Map<String, dynamic>> staff = [
    AdminApi.account('staff', id: 'staff-2', name: 'Bina Rai'),
    AdminApi.account('staff', id: 'staff-1', name: 'Asha Gurung'),
    AdminApi.account(
      'staff',
      id: 'gone',
      name: 'Chandra Inactive',
      status: 'inactive',
    ),
    AdminApi.account('dietitian', id: 'dietitian-1', name: 'Dt. Pratik Ojha'),
  ];
  Object? readError;
  Object? writeError;
  Object? staffError;
  bool brokenAnswer = false;
  Future<void>? gate;

  /// Answers like the server when the person already has a shift that date.
  bool askSecondShift = false;

  final requests = <String>[];

  /// The body of every change.
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    requests.add('ALL $path ${query?['role']}');
    if (staffError case final error?) throw error;
    return staff;
  }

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
    final from = query?['from'] as String?;
    final to = query?['to'] as String?;
    requests.add('$method $path${from == null ? '' : ' $from..$to'}');
    if (!path.startsWith('admin/staff-shifts')) return {};
    if (method != 'GET') bodies.add({...?data});
    await gate;
    if (method == 'GET') {
      if (readError case final error?) throw error;
      return {
        'from': from,
        'to': to,
        'shifts': [
          for (final shift in shifts)
            if ((shift['date'] as String).compareTo(from!) >= 0 &&
                (shift['date'] as String).compareTo(to!) <= 0)
              shift,
        ],
      };
    }
    if (writeError case final error?) throw error;
    if (askSecondShift && data?['confirm_second_shift'] != true) {
      throw _failure(
        409,
        'This staff member already has a shift on that date. Confirm the '
        'second shift to continue.',
        code: 'second-shift-confirmation',
      );
    }
    if (brokenAnswer) return {'shift': null};
    final parts = path.split('/');
    final id = parts.length > 2 ? parts[2] : 'new-${bodies.length}';
    final old = shifts.where((shift) => shift['id'] == id).firstOrNull;
    shifts.remove(old);
    if (path.endsWith('/cancel')) {
      return {
        'shift': {...old!, 'status': 'cancelled', 'can_change': false},
      };
    }
    final saved = shift(
      id,
      data!['staff_id'] as String,
      parseCalendarDate(data['date'] as String),
      data['shift_type'] as String,
      revision: (old?['revision'] as int? ?? 0) + 1,
    );
    shifts.add(saved);
    return {'shift': saved};
  }
}
