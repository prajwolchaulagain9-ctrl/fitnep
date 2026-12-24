import 'package:date_field/date_field.dart';
import 'package:fitnep/repo/follow_ups.dart';
import 'package:fitnep/view/follow_ups.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Team extends Fake implements FollowUpRepository {
  @override
  Future<FollowUpData> load(String path) async => {
    'queue': true,
    'people': [
      {'id': 'staff1', 'name': 'A team member with a very long name'},
    ],
  };
}

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      "Given a narrow phone in ${theme.brightness}, when the follow-up sheet opens, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              routeSessionProvider.overrideWith(
                (ref) async => (
                  uid: 'dietitian',
                  role: FitNepRole.dietitian,
                  auditRead: false,
                  paymentsVerify: false,
                  plansReview: false,
                ),
              ),
              followUpRepositoryProvider('dietitian')
                  .overrideWith((ref) => _Team()),
            ],
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    ref.watch(routeSessionProvider);
                    return const AddFollowUp('client');
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create follow-up'));
        await tester.pumpAndSettle();
        expect(find.byType(DateTimeFormField), findsOneWidget);
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Staff shift queue').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('on their shift'), findsOneWidget);
        await tester.ensureVisible(find.text('Create follow-up').last);
        await tester.tap(find.text('Create follow-up').last);
        await tester.pumpAndSettle();
        expect(find.text('Choose a due date'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
