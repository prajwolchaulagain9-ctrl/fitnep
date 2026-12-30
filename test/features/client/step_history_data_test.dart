import 'package:dio/dio.dart';
import 'package:fitnep/model/client/step_history.dart';
import 'package:fitnep/repo/authentication/hosted_session_service.dart';
import 'package:fitnep/repo/authentication/step_history_deletion_service.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/client/step_history_repository.dart';
import 'package:fitnep/repo/shared/backend_resolver.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/step_history_server.dart';

class _Firestore extends Fake implements FirebaseFirestore {}

DateTime _day(String date) => DateTime.parse('${date}T00:00:00Z');

Matcher _fails(StepHistoryDeletionProblem problem) => throwsA(
  isA<StepHistoryDeletionFailure>().having(
    (f) => f.problem,
    'problem',
    problem,
  ),
);

void main() {
  late StepHistoryServer server;
  late StepHistoryRepository repository;
  setUp(() {
    server = StepHistoryServer();
    repository = StepHistoryRepository(
      AuthorizationRepository(server.client(), _Firestore()),
    );
  });
  Future<StepHistory> load(String from, String to) =>
      repository.load('client', from: _day(from), to: _day(to));

  group('Weeks', () {
    test('Given times around Nepal midnight, when the week is chosen, then it follows the Nepal date and starts on Sunday', () {
      // Sunday December 27 starts in Nepal at 18:15 UTC on the 26th.
      final midnight = DateTime.utc(2026, 12, 26, 18, 15);
      final before = StepHistoryWeek.of(
        midnight.subtract(const Duration(milliseconds: 1)),
      );
      expect(before.start, _day('2026-12-20'));
      expect(before.lastDay, _day('2026-12-26'));
      final after = StepHistoryWeek.of(midnight.toLocal());
      expect(after.start, _day('2026-12-27'));
      expect(after.end, _day('2027-01-02'));
      expect(after.lastDay, _day('2026-12-27'), reason: 'never after today');
    });

    test('Given earlier weeks, when they are chosen, then they are whole weeks within the server limit', () {
      final now = DateTime.utc(2026, 12, 29, 6);
      for (final back in [1, 2, 60]) {
        final week = StepHistoryWeek.of(now, weeksBack: back);
        expect(week.start.weekday, DateTime.sunday);
        expect(week.lastDay, week.end);
        expect(week.end.difference(week.start).inDays, 6);
      }
      expect(StepHistoryWeek.of(now, weeksBack: 1).start, _day('2026-12-20'));
    });
  });

  group('Reading', () {
    test('Given saved, zero, missing and unfinished days, when they load, then each keeps its meaning', () async {
      server
        ..steps.addAll({'2026-12-27': 0, '2026-12-28': 8150, '2026-12-29': 12})
        ..unfinished.add('2026-12-28');
      final days = (await load('2026-12-26', '2026-12-29')).days;
      expect(days.map((d) => d.steps), [null, 0, 8150, 12]);
      expect(days.map((d) => d.complete), [false, true, false, false]);
      expect(days.map((d) => d.inProgress), [false, false, false, true]);
      expect(server.requests.single.uri.queryParameters, {
        'from': '2026-12-26',
        'to': '2026-12-29',
      });
    });

    test('Given no saved days, when they load, then the history is empty, but one real zero is not', () async {
      expect((await load('2026-12-20', '2026-12-26')).isEmpty, isTrue);
      server.steps['2026-12-22'] = 0;
      expect((await load('2026-12-20', '2026-12-26')).isEmpty, isFalse);
    });

    test('Given 90 and 91 days, when they are asked for, then only 90 reach the server', () async {
      expect((await load('2026-10-01', '2026-12-29')).days, hasLength(90));
      await expectLater(load('2026-09-30', '2026-12-29'), throwsArgumentError);
      await expectLater(load('2026-12-29', '2026-12-28'), throwsArgumentError);
      expect(server.requests, hasLength(1));
    });

    test('Given an incomplete or damaged answer, when it is read, then it is refused instead of shown as missing days', () async {
      Map<String, Object?> day(String date, Object? steps) => {
        'date': date,
        'steps': steps,
        'in_progress': false,
        'complete': true,
      };
      for (final days in [
        <Object>[],
        [day('2026-12-27', 1)],
        [day('2026-12-28', 1), day('2026-12-27', 1)],
        [day('2026-12-27', -1), day('2026-12-28', 1)],
        [day('2026-12-27', '5'), day('2026-12-28', 1)],
        [day('2026-02-30', 1), day('2026-12-28', 1)],
      ]) {
        server.nextAnswer = {'days': days};
        await expectLater(
          load('2026-12-27', '2026-12-28'),
          throwsFormatException,
        );
      }
    });
  });

  group('Deleting with the normal session', () {
    test('Given a confirmed deletion, when it completes, then only the own history was deleted, once', () async {
      await repository.deleteAll('client');
      expect(server.log, ['DELETE /clients/client/activity-days']);
    });

    test(
      'Given any other answer, when it returns, then it is never a success',
      () async {
        for (final (refusal, problem) in [
          ((401, 'session-ended'), StepHistoryDeletionProblem.signInAgain),
          ((403, 'permission-denied'), StepHistoryDeletionProblem.refused),
          ((503, 'activity-busy'), StepHistoryDeletionProblem.unconfirmed),
          ((500, 'internal'), StepHistoryDeletionProblem.unconfirmed),
        ]) {
          server.refusals.add(refusal);
          await expectLater(repository.deleteAll('client'), _fails(problem));
        }
        server.lost.add('DELETE');
        await expectLater(
          repository.deleteAll('client'),
          _fails(StepHistoryDeletionProblem.unconfirmed),
        );
        for (final answer in [
          <String, Object>{},
          {'deleted': false},
          'text',
        ]) {
          server.nextAnswer = answer;
          await expectLater(
            repository.deleteAll('client'),
            _fails(StepHistoryDeletionProblem.unconfirmed),
          );
        }
        expect(server.requests, hasLength(8), reason: 'nothing is sent twice');
      },
    );
  });

  group('Deleting without the current privacy policy', () {
    HostedIdentity? actor;
    late StepHistoryDeletionService service;
    setUp(() {
      actor = (uid: 'client', token: 'token-1', authTime: 100);
      service = StepHistoryDeletionService(
        identity: () async => actor,
        resolver: BackendResolver(candidates: ['https://api.test/']),
        dio: server.client(),
      );
    });
    const start = 'POST /sessions/step-history-deletion';
    const delete = 'DELETE /clients/client/activity-days';

    test('Given a recent sign-in, when it deletes, then exactly the two agreed requests are sent and no normal session starts', () async {
      await service.deleteOwnHistory('client');
      expect(server.log, [start, delete]);
      final [opened, deleted] = server.requests;
      expect(opened.data, isEmpty);
      expect(opened.uri.query, isEmpty);
      for (final request in server.requests) {
        expect(request.headers['Authorization'], 'Bearer token-1');
        expect(request.headers.keys, isNot(contains('X-FitNEP-Session')));
      }
      const header = StepHistoryDeletionService.sessionHeader;
      expect(header, 'X-FitNEP-Deletion-Session');
      expect(opened.headers.keys, isNot(contains(header)));
      expect(deleted.headers[header], StepHistoryServer.sessionId);
      expect(deleted.data, isNull);
      // Nothing of it stays behind for the next request.
      expect(service.dio.options.headers.keys, isNot(contains(header)));
      expect(
        service.dio.options.headers.keys,
        isNot(contains('Authorization')),
      );
    });

    test('Given an old sign-in or an ended session, when it deletes, then a new sign-in is needed', () async {
      server.refusals.add((401, 'recent-sign-in-required'));
      await expectLater(
        service.deleteOwnHistory('client'),
        _fails(StepHistoryDeletionProblem.signInAgain),
      );
      expect(server.log, [start], reason: 'nothing is deleted');
      // Expired between the two requests.
      server.refuseDelete = (401, 'unauthenticated');
      await expectLater(
        service.deleteOwnHistory('client'),
        _fails(StepHistoryDeletionProblem.signInAgain),
      );
      expect(server.log, [start, start, delete]);
    });

    test('Given busy, refusing or silent answers, when it deletes, then success is never claimed and a retry is safe', () async {
      server.steps['2026-12-28'] = 5;
      server.lost.add('DELETE');
      await expectLater(
        service.deleteOwnHistory('client'),
        _fails(StepHistoryDeletionProblem.unconfirmed),
      );
      await service.deleteOwnHistory('client');
      expect(server.log, [start, delete, start, delete]);
      server.refusals.add((503, 'unavailable'));
      await expectLater(
        service.deleteOwnHistory('client'),
        _fails(StepHistoryDeletionProblem.unconfirmed),
      );
      server.refusals.add((403, 'permission-denied'));
      await expectLater(
        service.deleteOwnHistory('client'),
        _fails(StepHistoryDeletionProblem.refused),
      );
      server.lost.add('POST');
      await expectLater(
        service.deleteOwnHistory('client'),
        _fails(StepHistoryDeletionProblem.unconfirmed),
      );
      expect(server.log.where((line) => line == delete), hasLength(2));
    });

    test('Given nobody or someone else is signed in, when it deletes, then nothing is sent', () async {
      for (final other in [
        null,
        (uid: 'other', token: 'token-2', authTime: 100),
      ]) {
        actor = other;
        await expectLater(
          service.deleteOwnHistory('client'),
          _fails(StepHistoryDeletionProblem.signInAgain),
        );
      }
      expect(server.requests, isEmpty);
    });

    test('Given a session for someone else or another purpose, when it starts, then no deletion is sent', () async {
      for (final wrong in [
        {'uid': 'other', 'session_id': 's', 'scope': 'delete_step_history'},
        {'uid': 'client', 'session_id': 's', 'scope': 'everything'},
        {'uid': 'client', 'scope': 'delete_step_history'},
      ]) {
        server.nextAnswer = wrong;
        await expectLater(
          service.deleteOwnHistory('client'),
          _fails(StepHistoryDeletionProblem.unconfirmed),
        );
      }
      expect(server.log, everyElement(start));
    });

    test('Given the account changes halfway, when the session has started, then no deletion is sent', () async {
      for (final next in [
        null,
        (uid: 'other', token: 't', authTime: 1),
        (uid: 'client', token: 't', authTime: 200),
      ]) {
        var reads = 0;
        final changing = StepHistoryDeletionService(
          identity: () async => reads++ == 0
              ? (uid: 'client', token: 'token-1', authTime: 100)
              : next,
          resolver: BackendResolver(candidates: ['https://api.test/']),
          dio: server.client(),
        );
        await expectLater(
          changing.deleteOwnHistory('client'),
          _fails(StepHistoryDeletionProblem.signInAgain),
        );
      }
      expect(server.log, [start, start, start]);
    });

    test('Given the phone cannot read the sign-in, when it deletes, then nothing is sent and it can be tried again', () async {
      final offline = StepHistoryDeletionService(
        identity: () async => throw DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.connectionError,
        ),
        resolver: BackendResolver(candidates: ['https://api.test/']),
        dio: server.client(),
      );
      await expectLater(
        offline.deleteOwnHistory('client'),
        _fails(StepHistoryDeletionProblem.unconfirmed),
      );
      expect(server.requests, isEmpty);
    });
  });
}
