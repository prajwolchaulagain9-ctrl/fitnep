import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fitnep/model/client/meal_photo.dart';
import 'package:fitnep/repo/client/meal_photo_repository.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _meal = (
  planId: 'plan-1',
  planVersion: 2,
  scheduledDate: '2026-12-10',
  mealKey: 'meal-0',
);

const _scheduledMeal = {
  'plan_id': 'plan-1',
  'plan_version': 2,
  'scheduled_date': '2026-12-10',
  'meal_key': 'meal-0',
};

const _photo = {
  'id': 'photo-1',
  'recorded_at': '2026-12-10T06:15:00.000Z',
  'details': {'content_type': 'image/png', ..._scheduledMeal},
};

Uint8List _png() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=',
);

void main() {
  late _Adapter adapter;
  late MealPhotoRepository repository;

  setUp(() {
    adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://fitnep.test/'))
      ..httpClientAdapter = adapter;
    repository = MealPhotoRepository(dio);
    addTearDown(() => dio.close(force: true));
  });

  test(
    "Given a failed meal photo upload, when it is retried, then the same raw bytes, meal identity, and upload ID are sent",
    () async {
      adapter.responses.addAll([
        _json({'error': 'Temporarily unavailable'}, 503),
        _json({
          'data': {'record': _photo},
        }, 201),
      ]);
      final original = _png();
      final upload = MealPhotoUpload(meal: _meal, bytes: original);
      original[0] = 0;

      await expectLater(
        repository.upload('client-1', upload),
        throwsA(_failure(MealPhotoFailureKind.unavailable, retryable: true)),
      );
      expect(adapter.requests, hasLength(1));

      final photo = await repository.upload('client-1', upload);
      expect(photo.id, 'photo-1');
      expect(photo.meal, _meal);
      expect(photo.recordedAt, DateTime.utc(2026, 12, 10, 6, 15));
      expect(adapter.requests, hasLength(2));
      expect(upload.id, matches(r'^[A-Za-z0-9_-]{16,128}$'));
      for (final (options, bytes) in adapter.requests) {
        expect(options.method, 'POST');
        expect(options.path, 'clients/client-1/records/meal-photos/scheduled');
        expect(options.contentType, 'image/png');
        expect(options.extra[ApiClient.expectedAccountUid], 'client-1');
        expect(options.headers['X-FitNep-Upload-Id'], upload.id);
        expect(
          jsonDecode(options.headers['X-FitNep-Scheduled-Meal'] as String),
          _scheduledMeal,
        );
        expect(bytes, _png());
      }
    },
  );

  test(
    "Given meal photo data, when it loads, then paginated metadata, legacy records, and protected image bytes are read",
    () async {
      const legacyPhoto = {
        'id': 'photo-2',
        'recorded_at': '2026-12-09T06:15:00.000Z',
        'details': {'content_type': 'image/png'},
      };
      adapter.responses.addAll([
        _json({
          'data': {
            'records': [_photo],
            'next_cursor': 'photo-1',
          },
        }),
        _json({
          'data': {
            'records': [legacyPhoto],
            'next_cursor': null,
          },
        }),
        _json({
          'data': {'record': _photo},
        }),
        ResponseBody.fromBytes(
          _png(),
          200,
          headers: {
            Headers.contentTypeHeader: ['image/png'],
          },
        ),
      ]);

      final page = await repository.list('client-1', viewerId: 'staff-1');
      final lastPage = await repository.list(
        'client-1',
        after: page.nextCursor,
        viewerId: 'staff-1',
      );
      final detail = await repository.get(
        'client-1',
        page.records.single.id,
        viewerId: 'staff-1',
      );
      final preview = await repository.preview(
        'client-1',
        detail.id,
        viewerId: 'staff-1',
      );

      expect(page.records.single.meal, _meal);
      expect(lastPage.nextCursor, isNull);
      expect(lastPage.records.single.meal, isNull);
      expect(detail.format, MealPhotoFormat.png);
      expect(preview, _png());
      final requests = adapter.requests.map((request) => request.$1).toList();
      expect(requests.map((request) => request.method), everyElement('GET'));
      expect(requests[0].queryParameters, isEmpty);
      expect(
        requests.map((request) => request.extra[ApiClient.expectedAccountUid]),
        everyElement('staff-1'),
      );
      expect(requests[1].queryParameters, {'after': 'photo-1'});
      expect(requests[2].path, 'clients/client-1/records/meal-photos/photo-1');
      expect(
        requests[3].path,
        'clients/client-1/records/meal-photos/photo-1/photo',
      );
    },
  );

  test(
    "Given meal photo access errors, when they occur, then disabled sharing, access denial, and upload conflicts are distinguished",
    () async {
      adapter.responses.addAll([
        _json({'code': 'meal-photo-sharing-required'}, 403),
        _json({'code': 'permission-denied'}, 403),
        _json({'error': 'Upload ID already in use.'}, 409),
      ]);
      final upload = MealPhotoUpload(meal: _meal, bytes: _png());

      await expectLater(
        repository.upload('client-1', upload),
        throwsA(_failure(MealPhotoFailureKind.sharingRequired)),
      );
      await expectLater(
        repository.preview('client-1', 'photo-1'),
        throwsA(_failure(MealPhotoFailureKind.accessDenied)),
      );
      await expectLater(
        repository.upload('client-1', upload),
        throwsA(_failure(MealPhotoFailureKind.conflict)),
      );
    },
  );

  test("Given an unsupported file or malformed success response, when the photo upload runs, then it is rejected", () async {
    expect(
      () => MealPhotoUpload(meal: _meal, bytes: Uint8List.fromList([1, 2, 3])),
      throwsA(_failure(MealPhotoFailureKind.invalidPhoto)),
    );

    adapter.responses.add(
      _json({
        'data': {'record': _photo},
      }),
    );
    await expectLater(
      repository.get('client-1', 'photo-2'),
      throwsA(_failure(MealPhotoFailureKind.invalidResponse)),
    );
  });

  test(
    "Given a hosted-session connection failure before upload, when the photo upload runs, then the failure stays retryable",
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://fitnep.test/'));
      addTearDown(() => dio.close(force: true));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException(
                requestOptions: options,
                error: DioException.connectionError(
                  requestOptions: RequestOptions(path: 'sessions/me'),
                  reason: 'Offline',
                ),
              ),
            );
          },
        ),
      );
      await expectLater(
        MealPhotoRepository(dio)
            .upload('client-1', MealPhotoUpload(meal: _meal, bytes: _png())),
        throwsA(_failure(MealPhotoFailureKind.connection, retryable: true)),
      );
    },
  );
}

Matcher _failure(MealPhotoFailureKind kind, {bool retryable = false}) =>
    isA<MealPhotoFailure>()
        .having((failure) => failure.kind, 'kind', kind)
        .having((failure) => failure.retryable, 'retryable', retryable);

ResponseBody _json(Map<String, Object?> body, [int status = 200]) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

class _Adapter implements HttpClientAdapter {
  final responses = <ResponseBody>[];
  final requests = <(RequestOptions, Uint8List)>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = BytesBuilder();
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.add(chunk);
      }
    }
    requests.add((options, bytes.takeBytes()));
    return responses.removeAt(0);
  }

  @override
  void close({bool force = false}) {}
}
