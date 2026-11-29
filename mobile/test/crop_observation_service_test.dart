import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_observation_service.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('URL, request, and success contracts', () {
    test(
      'create uses the nested URL, bearer header, and exact payload',
      () async {
        var calls = 0;
        final fixture = await _fixture((request) async {
          calls += 1;
          expect(request.method, 'POST');
          expect(request.url.path, '/api/v1/crops/12/observations');
          expect(request.url.query, isEmpty);
          expect(request.headers['authorization'], 'Bearer access-a');
          expect(request.headers['content-type'], 'application/json');
          expect(jsonDecode(request.body), {
            'observation_date': '2026-11-27',
            'category': 'growth',
            'notes': 'New leaves appeared. 🌱',
          });
          expect(request.url.toString(), isNot(contains('access-a')));
          return http.Response(jsonEncode(_observationJson(41)), 201);
        });

        final observation = await fixture.service.createObservation(
          12,
          _create(notes: '  New leaves appeared. 🌱  '),
        );

        expect(observation.id, 41);
        expect(observation.cropCycleId, 12);
        expect(calls, 1);
      },
    );

    test('list uses exact defaults and preserves authoritative page', () async {
      final fixture = await _fixture((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/crops/12/observations');
        expect(request.url.queryParameters, {'limit': '100', 'offset': '0'});
        expect(request.headers['authorization'], 'Bearer access-a');
        expect(request.url.toString(), isNot(contains('access-a')));
        return http.Response(
          jsonEncode([_observationJson(2), _observationJson(1)]),
          200,
        );
      });

      final observations = await fixture.service.listObservations(12);
      expect(observations.map((item) => item.id), [2, 1]);
      expect(() => observations.add(_observation(3)), throwsUnsupportedError);
    });

    test(
      'list encodes explicit pagination and accepts an empty page',
      () async {
        final fixture = await _fixture((request) async {
          expect(request.url.queryParameters, {'limit': '20', 'offset': '40'});
          return http.Response('[]', 200);
        });
        expect(
          await fixture.service.listObservations(12, limit: 20, offset: 40),
          isEmpty,
        );
      },
    );

    test(
      'list preserves duplicate IDs for future presentation deduplication',
      () async {
        final fixture = await _fixture(
          (_) async => http.Response(
            jsonEncode([_observationJson(5), _observationJson(5)]),
            200,
          ),
        );
        final result = await fixture.service.listObservations(12);
        expect(result.map((item) => item.id), [5, 5]);
      },
    );

    test(
      'detail uses exact nested URL and validates returned identity',
      () async {
        final fixture = await _fixture((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/api/v1/crops/12/observations/41');
          expect(request.url.query, isEmpty);
          return http.Response(jsonEncode(_observationJson(41)), 200);
        });
        final observation = await fixture.service.getObservation(12, 41);
        expect(observation.id, 41);
        expect(observation.cropCycleId, 12);
      },
    );
  });

  group('local validation does not dispatch', () {
    test('rejects invalid parent and observation IDs', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('{}', 500);
      });
      for (final id in [0, -1]) {
        await expectLater(
          fixture.service.listObservations(id),
          _failure(CropObservationFailureType.validation),
        );
        await expectLater(
          fixture.service.createObservation(id, _create()),
          _failure(CropObservationFailureType.validation),
        );
        await expectLater(
          fixture.service.getObservation(12, id),
          _failure(CropObservationFailureType.validation),
        );
      }
      expect(calls, 0);
    });

    test('rejects invalid pagination bounds', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('[]', 200);
      });
      for (final values in [(0, 0), (101, 0), (20, -1)]) {
        await expectLater(
          fixture.service.listObservations(
            12,
            limit: values.$1,
            offset: values.$2,
          ),
          _failure(CropObservationFailureType.validation),
        );
      }
      expect(calls, 0);
    });

    test('rejects invalid create data before authentication or HTTP', () async {
      var calls = 0;
      final client = ApiClient(
        client: MockClient((_) async {
          calls += 1;
          return http.Response('{}', 500);
        }),
      );
      final service = CropObservationService(
        apiClient: client,
        session: AuthSession(tokenStore: MemoryAuthTokenStore()),
        authService: AuthService(client),
      );
      await expectLater(
        service.createObservation(12, _create(notes: '   ')),
        _failure(CropObservationFailureType.validation),
      );
      await expectLater(
        service.createObservation(12, _create(notes: '🌱' * 10001)),
        _failure(CropObservationFailureType.validation),
      );
      expect(calls, 0);
    });
  });

  group('authoritative response validation', () {
    test('list rejects a non-array and mixed invalid entries', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return calls == 1
            ? http.Response(jsonEncode({'items': []}), 200)
            : http.Response(
                jsonEncode([
                  _observationJson(1),
                  {'id': 2},
                ]),
                200,
              );
      });
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.invalidResponse),
      );
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.invalidResponse),
      );
    });

    test(
      'list rejects malformed JSON, wrong parents, and oversized pages',
      () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return switch (calls) {
            1 => http.Response('not-json', 200),
            2 => http.Response(
              jsonEncode([_observationJson(1, cropCycleId: 99)]),
              200,
            ),
            _ => http.Response(
              jsonEncode([_observationJson(1), _observationJson(2)]),
              200,
            ),
          };
        });
        for (var index = 0; index < 2; index += 1) {
          await expectLater(
            fixture.service.listObservations(12),
            _failure(CropObservationFailureType.invalidResponse),
          );
        }
        await expectLater(
          fixture.service.listObservations(12, limit: 1),
          _failure(CropObservationFailureType.invalidResponse),
        );
      },
    );

    test('detail rejects wrong observation and parent identities', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response(
          jsonEncode(
            calls == 1
                ? _observationJson(42)
                : _observationJson(41, cropCycleId: 99),
          ),
          200,
        );
      });
      for (var index = 0; index < 2; index += 1) {
        await expectLater(
          fixture.service.getObservation(12, 41),
          _failure(CropObservationFailureType.invalidResponse),
        );
      }
    });

    test('detail rejects missing fields and unexpected types', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        final json = _observationJson(41);
        if (calls == 1) {
          json.remove('created_at');
        } else {
          json['id'] = '41';
        }
        return http.Response(jsonEncode(json), 200);
      });
      for (var index = 0; index < 2; index += 1) {
        await expectLater(
          fixture.service.getObservation(12, 41),
          _failure(CropObservationFailureType.invalidResponse),
        );
      }
    });

    test('GET unexpected success status is invalid response', () async {
      final fixture = await _fixture(
        (_) async => http.Response(jsonEncode(_observationJson(41)), 206),
      );
      await expectLater(
        fixture.service.getObservation(12, 41),
        _failure(CropObservationFailureType.invalidResponse),
      );
    });
  });

  group('authentication and GET retry', () {
    test('missing session fails before dispatch', () async {
      var calls = 0;
      final client = ApiClient(
        client: MockClient((_) async {
          calls += 1;
          return http.Response('[]', 200);
        }),
      );
      final service = CropObservationService(
        apiClient: client,
        session: AuthSession(tokenStore: MemoryAuthTokenStore()),
        authService: AuthService(client),
      );
      await expectLater(
        service.listObservations(12),
        _failure(CropObservationFailureType.unauthorized),
      );
      expect(calls, 0);
    });

    test('expired access refreshes before create and sends one POST', () async {
      var postCalls = 0;
      final now = DateTime.utc(2026, 11, 28, 12);
      final fixture = await _fixture(
        (request) async {
          if (request.url.path.endsWith('/refresh')) return _refreshResponse();
          postCalls += 1;
          expect(request.headers['authorization'], 'Bearer access-b');
          return http.Response(jsonEncode(_observationJson(41)), 201);
        },
        now: now,
        accessLifetime: const Duration(seconds: 1),
      );
      await fixture.service.createObservation(12, _create());
      expect(postCalls, 1);
    });

    test('list GET 401 refreshes once and retries with new token', () async {
      var getCalls = 0;
      var refreshCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshCalls += 1;
          return _refreshResponse();
        }
        getCalls += 1;
        if (getCalls == 1) return http.Response('not-json', 401);
        expect(request.headers['authorization'], 'Bearer access-b');
        return http.Response('[]', 200);
      });
      await fixture.service.listObservations(12);
      expect((getCalls, refreshCalls), (2, 1));
    });

    test('detail GET applies the same one-time refresh policy', () async {
      var getCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) return _refreshResponse();
        getCalls += 1;
        if (getCalls == 1) return http.Response('{}', 401);
        return http.Response(jsonEncode(_observationJson(41)), 200);
      });
      expect((await fixture.service.getObservation(12, 41)).id, 41);
      expect(getCalls, 2);
    });

    test('second GET 401 is terminal without a retry loop', () async {
      var getCalls = 0;
      var refreshCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshCalls += 1;
          return _refreshResponse();
        }
        getCalls += 1;
        return http.Response('{}', 401);
      });
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.unauthorized),
      );
      expect((getCalls, refreshCalls), (2, 1));
    });

    test('POST 401 is terminal and never refreshed or replayed', () async {
      var postCalls = 0;
      var refreshCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshCalls += 1;
          return _refreshResponse();
        }
        postCalls += 1;
        return http.Response('not-json', 401);
      });
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _failure(CropObservationFailureType.unauthorized),
      );
      expect((postCalls, refreshCalls), (1, 0));
    });
  });

  group('status and sanitized failure mapping', () {
    test('maps parent and observation 404 separately', () async {
      final fixture = await _fixture(
        (_) async => http.Response('{"detail":"private owner data"}', 404),
      );
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.parentNotFound),
      );
      await expectLater(
        fixture.service.getObservation(12, 41),
        _failure(CropObservationFailureType.observationNotFound),
      );
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _failure(CropObservationFailureType.parentNotFound),
      );
    });

    test('HTTP 422 is a definite validation rejection', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('{"detail":"secret raw input"}', 422);
      });
      await expectLater(
        fixture.service.createObservation(12, _create()),
        throwsA(
          isA<CropObservationException>()
              .having(
                (error) => error.type,
                'type',
                CropObservationFailureType.validation,
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('secret')),
              ),
        ),
      );
      expect(calls, 1);
    });

    test(
      'GET network, timeout, and server errors remain read failures',
      () async {
        final network = await _fixture(
          (request) async => throw http.ClientException('private', request.url),
        );
        await expectLater(
          network.service.listObservations(12),
          _failure(CropObservationFailureType.network),
        );

        final timeout = await _fixture(
          (_) async => Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 1),
        );
        await expectLater(
          timeout.service.listObservations(12),
          _failure(CropObservationFailureType.timeout),
        );

        final server = await _fixture(
          (_) async => http.Response('{"detail":"SQL secret"}', 500),
        );
        await expectLater(
          server.service.listObservations(12),
          throwsA(
            isA<CropObservationException>()
                .having(
                  (error) => error.type,
                  'type',
                  CropObservationFailureType.server,
                )
                .having(
                  (error) => error.message,
                  'message',
                  isNot(contains('secret')),
                ),
          ),
        );
      },
    );
  });

  group('create uncertainty and one-shot dispatch', () {
    test('success dispatches exactly one POST', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response(jsonEncode(_observationJson(41)), 201);
      });
      await fixture.service.createObservation(12, _create());
      expect(calls, 1);
    });

    for (final status in [200, 202, 500, 503]) {
      test('HTTP $status is ambiguous and sent once', () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return http.Response(jsonEncode(_observationJson(41)), status);
        });
        await expectLater(
          fixture.service.createObservation(12, _create()),
          _ambiguousFailure(),
        );
        expect(calls, 1);
      });
    }

    test('malformed 201 and wrong parent are ambiguous', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return calls == 1
            ? http.Response('not-json', 201)
            : http.Response(
                jsonEncode(_observationJson(41, cropCycleId: 99)),
                201,
              );
      });
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      expect(calls, 2);
    });

    test('network failure and timeout after dispatch are ambiguous', () async {
      var networkCalls = 0;
      final network = await _fixture((request) async {
        networkCalls += 1;
        throw http.ClientException('JWT secret transport', request.url);
      });
      await expectLater(
        network.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      expect(networkCalls, 1);

      var timeoutCalls = 0;
      final timeout = await _fixture((_) {
        timeoutCalls += 1;
        return Completer<http.Response>().future;
      }, timeout: const Duration(milliseconds: 1));
      await expectLater(
        timeout.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      expect(timeoutCalls, 1);
    });

    test(
      'unexpected non-ApiException after dispatch is normalized and ambiguous',
      () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          throw StateError('raw transport secret');
        });

        await expectLater(
          fixture.service.createObservation(12, _create()),
          _ambiguousFailure(),
        );
        expect(calls, 1);
      },
    );
  });

  group('session generation safety', () {
    test('logout during list discards delayed success', () async {
      final response = Completer<http.Response>();
      final started = Completer<void>();
      final fixture = await _fixture((request) {
        if (request.url.path.endsWith('/logout')) {
          return Future.value(http.Response('', 204));
        }
        started.complete();
        return response.future;
      });
      final pending = fixture.service.listObservations(12);
      final expectation = expectLater(
        pending,
        _failure(CropObservationFailureType.staleSession),
      );
      await started.future;
      await fixture.session.logout(fixture.authService);
      response.complete(http.Response('[]', 200));
      await expectation;
    });

    test(
      'account replacement during detail discards delayed response',
      () async {
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          expect(request.headers['authorization'], 'Bearer access-a');
          started.complete();
          return response.future;
        });
        final pending = fixture.service.getObservation(12, 41);
        final expectation = expectLater(
          pending,
          _failure(CropObservationFailureType.staleSession),
        );
        await started.future;
        await fixture.session.establishVerified(
          _tokens('new-access'),
          _profile(99),
        );
        response.complete(http.Response(jsonEncode(_observationJson(41)), 200));
        await expectation;
      },
    );

    for (final outcome in ['success', 'failure']) {
      test('logout during create discards delayed $outcome', () async {
        var postCalls = 0;
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          if (request.url.path.endsWith('/logout')) {
            return Future.value(http.Response('', 204));
          }
          postCalls += 1;
          expect(request.headers['authorization'], 'Bearer access-a');
          started.complete();
          return response.future;
        });
        final pending = fixture.service.createObservation(12, _create());
        final expectation = expectLater(
          pending,
          _failure(CropObservationFailureType.staleSession),
        );
        await started.future;
        await fixture.session.logout(fixture.authService);
        if (outcome == 'success') {
          response.complete(
            http.Response(jsonEncode(_observationJson(41)), 201),
          );
        } else {
          response.completeError(http.ClientException('private failure'));
        }
        await expectation;
        expect(postCalls, 1);
      });
    }

    test(
      'account replacement during create never dispatches new credentials',
      () async {
        var postCalls = 0;
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          postCalls += 1;
          expect(request.headers['authorization'], 'Bearer access-a');
          started.complete();
          return response.future;
        });
        final pending = fixture.service.createObservation(12, _create());
        final expectation = expectLater(
          pending,
          _failure(CropObservationFailureType.staleSession),
        );
        await started.future;
        await fixture.session.establishVerified(
          _tokens('replacement-access'),
          _profile(99),
        );
        response.complete(http.Response(jsonEncode(_observationJson(41)), 201));
        await expectation;
        expect(postCalls, 1);
      },
    );

    test('account replacement before GET refresh prevents replay', () async {
      var getCalls = 0;
      final first = Completer<http.Response>();
      final started = Completer<void>();
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) return _refreshResponse();
        getCalls += 1;
        started.complete();
        return first.future;
      });
      final pending = fixture.service.listObservations(12);
      final expectation = expectLater(
        pending,
        _failure(CropObservationFailureType.staleSession),
      );
      await started.future;
      await fixture.session.establishVerified(
        _tokens('replacement-access'),
        _profile(99),
      );
      first.complete(http.Response('{}', 401));
      await expectation;
      expect(getCalls, 1);
    });
  });
}

Matcher _failure(CropObservationFailureType type) => throwsA(
  isA<CropObservationException>().having((error) => error.type, 'type', type),
);

Matcher _ambiguousFailure() => throwsA(
  isA<CropObservationException>()
      .having(
        (error) => error.type,
        'type',
        CropObservationFailureType.ambiguousCreation,
      )
      .having(
        (error) => error.message,
        'message',
        contains('may have been saved'),
      )
      .having((error) => error.message, 'message', isNot(contains('secret'))),
);

Future<_Fixture> _fixture(
  MockClientHandler handler, {
  DateTime? now,
  Duration accessLifetime = const Duration(minutes: 30),
  Duration timeout = const Duration(seconds: 1),
}) async {
  final clock = now ?? DateTime.utc(2026, 11, 28, 12);
  final client = ApiClient(client: MockClient(handler), timeout: timeout);
  final authService = AuthService(client, clock: () => clock);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => clock,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'access-a',
      refreshToken: 'refresh-a',
      issuedAt: clock,
      expiresIn: accessLifetime,
      refreshExpiresIn: const Duration(days: 7),
    ),
    _profile(7, now: clock),
  );
  return _Fixture(
    service: CropObservationService(
      apiClient: client,
      session: session,
      authService: authService,
    ),
    session: session,
    authService: authService,
  );
}

CropObservationCreate _create({String notes = 'New leaves appeared. 🌱'}) =>
    CropObservationCreate(
      observationDate: DateTime.utc(2026, 11, 27),
      category: CropObservationCategory.growth,
      notes: notes,
    );

Map<String, Object?> _observationJson(int id, {int cropCycleId = 12}) => {
  'id': id,
  'crop_cycle_id': cropCycleId,
  'observation_date': '2026-11-27',
  'category': 'growth',
  'notes': 'New leaves appeared.',
  'created_at': '2026-11-27T14:20:10.123456Z',
  'updated_at': '2026-11-27T14:20:10.123456Z',
};

CropObservation _observation(int id) =>
    CropObservation.fromJson(_observationJson(id));

http.Response _refreshResponse() => http.Response(
  jsonEncode({
    'access_token': 'access-b',
    'refresh_token': 'refresh-b',
    'token_type': 'bearer',
    'expires_in': 1800,
    'refresh_expires_in': 604800,
  }),
  200,
);

LoginResponse _tokens(String access) => LoginResponse(
  accessToken: access,
  refreshToken: 'replacement-refresh',
  issuedAt: DateTime.utc(2026, 11, 28, 12),
  expiresIn: const Duration(minutes: 30),
  refreshExpiresIn: const Duration(days: 7),
);

UserProfile _profile(int id, {DateTime? now}) => UserProfile(
  id: id,
  name: 'Farmer $id',
  email: 'farmer$id@example.com',
  preferredLanguage: 'English',
  isActive: true,
  createdAt: now ?? DateTime.utc(2026, 11, 28, 12),
);

class _Fixture {
  const _Fixture({
    required this.service,
    required this.session,
    required this.authService,
  });

  final CropObservationService service;
  final AuthSession session;
  final AuthService authService;
}
