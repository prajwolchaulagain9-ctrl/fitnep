import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fitnep/repo/client/progress_photo_repository.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/view/client/pages/progress_photo_history_page.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);
const _path = 'clients/client-1/records/progress-photos';

void main() {
  testWidgets(
    "Given dated progress photos, when the history page opens or consent is withdrawn, then it lists them and clears a dietitian preview after withdrawal",
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var shared = true;
      final requests = <RequestOptions>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              final isList = options.path == _path;
              final isImage = options.path.endsWith('/photo');
              final response = Response<Object?>(
                requestOptions: options,
                statusCode: shared ? 200 : 403,
                headers: isImage
                    ? Headers.fromMap({
                        Headers.contentTypeHeader: ['image/png'],
                      })
                    : null,
                data: !shared
                    ? null
                    : isImage
                    ? _png
                    : {
                        'data': {
                          if (isList) ...{
                            'records': [
                              if (options.queryParameters['after'] == null)
                                {
                                  'id': 'older',
                                  'recorded_at': '2026-12-16T20:00:00Z',
                                }
                              else
                                {
                                  'id': 'recent',
                                  'recorded_at': '2026-12-17T20:00:00Z',
                                },
                            ],
                            'next_cursor':
                                options.queryParameters['after'] == null
                                ? 'older'
                                : null,
                          } else
                            'record': {'id': 'recent'},
                        },
                      },
              );
              if (shared) {
                handler.resolve(response);
              } else {
                handler.reject(
                  DioException.badResponse(
                    statusCode: 403,
                    requestOptions: options,
                    response: response,
                  ),
                );
              }
            },
          ),
        );
      addTearDown(dio.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeSessionProvider.overrideWith(
              (_) async => _session(FitNepRole.dietitian),
            ),
            progressPhotoRepositoryProvider.overrideWithValue(
              ProgressPhotoRepository(dio),
            ),
          ],
          child: const MaterialApp(
            home: ProgressPhotoHistoryPage(
              viewer: (clientId: 'client-1', viewerId: 'viewer-1'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final recent = find.textContaining('Dec 18, 2026');
      final older = find.textContaining('Dec 17, 2026');
      expect(
        tester.getTopLeft(recent).dy,
        lessThan(tester.getTopLeft(older).dy),
      );
      expect(find.byType(Image), findsNothing);
      expect(requests.map((request) => request.path), [_path, _path]);

      await tester.tap(recent);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(requests.last.path, '$_path/recent/photo');
      expect(requests.last.responseType, ResponseType.bytes);

      shared = false;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(
        requests.any((request) => request.path == '$_path/recent'),
        isTrue,
      );
      expect(
        requests.every(
          (request) =>
              request.extra[ApiClient.expectedAccountUid] == 'viewer-1',
        ),
        isTrue,
      );
      expect(find.byType(Image), findsNothing);
      expect(find.text('Could not open this photo'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Could not load progress photos'), findsOneWidget);
      expect(recent, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    "Given a staff member, when they try to open progress photo history, then they cannot open it",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeSessionProvider.overrideWith(
              (_) async => _session(FitNepRole.staff),
            ),
            progressPhotoRepositoryProvider.overrideWith(
              (_) => throw StateError('Unexpected photo request'),
            ),
          ],
          child: const MaterialApp(
            home: ProgressPhotoHistoryPage(
              viewer: (clientId: 'client-1', viewerId: 'viewer-1'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Progress photos are unavailable for this account.'),
        findsOneWidget,
      );
    },
  );
}

RouteSession _session(FitNepRole role) => (
  uid: 'viewer-1',
  role: role,
  auditRead: false,
  paymentsVerify: false,
  plansReview: false,
);
