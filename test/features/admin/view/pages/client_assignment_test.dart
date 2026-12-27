import 'package:dio/dio.dart';

import '../../../../support/admin_local_datasource.dart';
import '../../../../support/theme_colors.dart';

import 'package:fitnep/repo/admin/client_assignment_repository.dart';
import 'package:fitnep/model/admin/client_entity.dart';
import 'package:fitnep/model/admin/staff_account_entity.dart';
import 'package:fitnep/viewmodel/admin/client_profile_controller.dart';
import 'package:fitnep/viewmodel/admin/client_list_controller.dart';
import 'package:fitnep/view/admin/pages/client_profile_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("Given the assignment API, when the assignment page opens, then current client counts load", () async {
    late RequestOptions captured;
    final dio = Dio(BaseOptions(baseUrl: 'https://fitnep.test/'));
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          captured = request;
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: request,
              data: {
                'data': {
                  'counts': {'dietitian-1': 4, 'dietitian-2': 1},
                },
              },
            ),
          );
        },
      ),
    );

    final counts = await ClientAssignmentRepository(dio)
        .dietitianClientCounts();

    expect(captured.path, 'admin/client-assignments/dietitian-counts');
    expect(counts, {'dietitian-1': 4, 'dietitian-2': 1});
  });

  // The selected row is blue in light mode and sage green in dark mode.
  for (final (clientId, isActive, theme, selectedRow) in [
    ('client_001', true, AppTheme.light, const Color(0xFFE0EBFC)),
    ('client_005', false, AppTheme.dark, const Color(0xFF25302C)),
  ]) {
    testWidgets(
      "Given a narrow screen without a package, when the admin assigns $clientId, then the assignment succeeds",
      (tester) async {
        tester.view.physicalSize = const Size(320, 680);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = _AssignmentApi();
        addTearDown(api.dio.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              adminDatasourceProvider.overrideWithValue(
                _AssignmentDatasource(),
              ),
              clientAssignmentRepositoryProvider.overrideWithValue(
                ClientAssignmentRepository(api.dio),
              ),
              activeDietitiansProvider.overrideWith(
                (ref) async => [
                  DietitianAssignmentOption(
                    dietitian: const StaffAccount(
                      uid: 'dietitian-new',
                      name: 'Dr. Alexandrina Long Dietitian Name',
                      email: 'dietitian@fitnep.test',
                      role: StaffRole.dietitian,
                      isActive: true,
                    ),
                    currentClientCount: api.assignedDietitianId == null ? 7 : 8,
                  ),
                ],
              ),
            ],
            child: MaterialApp(
              theme: theme,
              home: ClientProfilePage(clientId: clientId),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        final viewPlans = find.widgetWithText(FilledButton, 'View diet plans');
        expect(viewPlans.hitTestable(), findsOneWidget);
        expect(tester.widget<FilledButton>(viewPlans).onPressed, isNull);
        final button = find.widgetWithText(OutlinedButton, 'Assign dietitian');

        await tester.scrollUntilVisible(
          button,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Unassigned'), findsOneWidget);
        expect(
          find.textContaining('when the account is reactivated'),
          isActive ? findsNothing : findsOneWidget,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('7 active clients'), findsOneWidget);
        final option = find.widgetWithText(
          ListTile,
          'Dr. Alexandrina Long Dietitian Name',
        );
        expect(rowFill(tester, option), Colors.transparent);
        await tester.tap(find.text('Dr. Alexandrina Long Dietitian Name'));
        await tester.pumpAndSettle();

        expect(api.assignedDietitianId, 'dietitian-new');
        expect(api.assignedClientPath, 'admin/client-assignments/$clientId');
        expect(find.text('Dietitian assignment saved.'), findsOneWidget);
        expect(
          find.text('Dr. Alexandrina Long Dietitian Name'),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          viewPlans,
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          tester.widget<FilledButton>(viewPlans).onPressed,
          isActive ? isNotNull : isNull,
        );

        await tester.pump(const Duration(seconds: 4));
        final changeDietitian = find.widgetWithText(
          OutlinedButton,
          'Change dietitian',
        );
        await tester.scrollUntilVisible(
          changeDietitian,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(changeDietitian);
        await tester.pumpAndSettle();
        expect(find.text('8 active clients'), findsOneWidget);
        expect(rowFill(tester, option.last), selectedRow);
        expect(
          contrast(theme.listTileTheme.selectedColor!, selectedRow),
          greaterThanOrEqualTo(4.5),
        );
      },
    );
  }
}

class _AssignmentDatasource extends AdminLocalDatasource {
  @override
  Future<ClientEntity> getClientById(String id) async =>
      (await super.getClientById(id)).copyWith(
        packageName: 'No current package',
        packageId: '',
        assignedDietitianName: '',
        assignedDietitianId: '',
      );
}

class _AssignmentApi {
  _AssignmentApi() {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(request.method, 'PUT');
          assignedClientPath = request.path;
          assignedDietitianId =
              (request.data as Map<String, dynamic>)['dietitian_id'] as String;
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: request,
              data: const {},
            ),
          );
        },
      ),
    );
  }

  final Dio dio = Dio(BaseOptions(baseUrl: 'https://fitnep.test/'));
  String? assignedDietitianId;
  String? assignedClientPath;
}
