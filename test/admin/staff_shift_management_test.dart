import 'package:dio/dio.dart';
import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/staff/models/staff_shift.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/admin/screens/staff_shift_form_page.dart';
import 'package:fitnep/admin/screens/staff_shift_management_page.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/staff/providers/team_schedule_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/team_schedule.dart';
import 'admin_fakes.dart';

/// Monday, February 1, 8:00 AM in Nepal: Monday's morning shift has started.
final _mondayMorning = DateTime.utc(2027, 2, 1, 2, 15);

final _add = find.byKey(StaffShiftManagementPage.addKey);
final _save = find.byKey(StaffShiftFormPage.saveKey);
final _staffField = find.byKey(StaffShiftFormPage.staffKey);

void main() {
  group('add', () {
    // A shift for an inactive account would leave that time without anyone who
    // can sign in.
    testWidgets(
      'Given an active staff member, when the admin adds a shift, then the shift appears',
      (tester) async {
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
        expect(
          find.textContaining(' the next day (Nepal time)'),
          findsOneWidget,
        );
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
      },
    );

    // After a lost answer the shift may already be saved. Repeating it with the
    // same request ID cannot add it twice; a different shift needs a new ID.
    testWidgets(
      'Given an unclear shift response, when the admin retries, then success requires confirmation and retries are safe',
      (tester) async {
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
      },
    );
  });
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
