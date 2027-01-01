import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/admin/screens/admin_attendance_page.dart';
import 'package:fitnep/admin/screens/attendance_details_page.dart';
import 'package:fitnep/admin/screens/attendance_forms.dart';
import 'package:fitnep/admin/widgets/admin_reason_fields.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/staff/providers/team_schedule_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/staff_attendance.dart';
import 'admin_fakes.dart';

final _monday = DateTime.utc(2027, 2);

/// Monday, 9:00 PM in Nepal: self check-out for the morning shift has closed.
final _now = DateTime.utc(2027, 2, 1, 15, 15);

final _resolve = find.byKey(AttendanceDetailsPage.resolveKey);
final _approve = find.byKey(AttendanceDetailsPage.approveKey);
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
  group('missing checkout', () {
    // Attendance decides paid hours, so an admin's time needs a reason the
    // staff member can read and a separate internal note. Cancelling must send
    // nothing.
    testWidgets(
      'Given a missing finish time, when an admin verifies it, then a reason and confirmation are required',
      (tester) async {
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
        expect(
          find.text('Enter a reason for the staff member.'),
          findsOneWidget,
        );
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
        expect(
          find.byKey(const Key('attendance_review_empty')),
          findsOneWidget,
        );
      },
    );
  });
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
