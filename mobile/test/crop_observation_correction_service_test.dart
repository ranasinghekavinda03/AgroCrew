import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_observation_correction_service.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation_correction.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('request correctness and success', () {
    test('POST uses nested URL, auth, UUID header, and exact body', () async {
      final fixture = await _fixture((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/crops/7/observations/18/corrections');
        expect(request.url.query, isEmpty);
        expect(request.headers['authorization'], 'Bearer access-a');
        expect(request.headers['idempotency-key'], _key);
        expect(jsonDecode(request.body), {
          'supersedes_correction_id': null,
          'observation_date': '2026-11-30',
          'category': 'growth',
          'notes': 'Corrected note',
          'reason': 'Wrong date',
        });
        expect(request.body, isNot(contains('idempotency_key')));
        return http.Response(jsonEncode(_correctionJson(31)), 201);
      });
      expect((await fixture.service.createCorrection(_intent())).id, 31);
    });

    test('GET uses nested URL and explicit pagination', () async {
      final fixture = await _fixture((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/crops/7/observations/18/corrections');
        expect(request.url.queryParameters, {'limit': '20', 'offset': '40'});
        expect(request.headers['authorization'], 'Bearer access-a');
        return http.Response(jsonEncode(_history(limit: 20, offset: 40)), 200);
      });
      final result = await fixture.service.getCorrectionHistory(
        7,
        18,
        limit: 20,
        offset: 40,
      );
      expect(result.corrections, isEmpty);
      expect(result.latest.source, CropObservationLatestSource.original);
    });

    test('returns paginated history with independent latest', () async {
      final fixture = await _fixture(
        (_) async => http.Response(
          jsonEncode(
            _history(
              corrections: [_correctionJson(32, predecessor: 31)],
              latest: _latestCorrection(99),
              limit: 1,
              offset: 1,
            ),
          ),
          200,
        ),
      );
      final result = await fixture.service.getCorrectionHistory(
        7,
        18,
        limit: 1,
        offset: 1,
      );
      expect(result.corrections.single.id, 32);
      expect(result.latest.correctionId, 99);
    });

    test('explicit same-intent replay accepts identical HTTP 201', () async {
      var calls = 0;
      final fixture = await _fixture((request) async {
        calls += 1;
        expect(request.headers['idempotency-key'], _key);
        return http.Response(jsonEncode(_correctionJson(31)), 201);
      });
      final intent = _intent();
      expect((await fixture.service.createCorrection(intent)).id, 31);
      expect((await fixture.service.createCorrection(intent)).id, 31);
      expect(calls, 2);
      expect(intent.idempotencyKey, _key);
    });
  });

  group('local validation', () {
    test('invalid target and pagination dispatch no HTTP', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('{}', 500);
      });
      for (final target in [(0, 18), (7, 0), (-1, 18)]) {
        await expectLater(
          fixture.service.getCorrectionHistory(target.$1, target.$2),
          _failure(CropObservationCorrectionFailureType.validation),
        );
      }
      for (final page in [(0, 0), (101, 0), (1, -1)]) {
        await expectLater(
          fixture.service.getCorrectionHistory(
            7,
            18,
            limit: page.$1,
            offset: page.$2,
          ),
          _failure(CropObservationCorrectionFailureType.validation),
        );
      }
      expect(calls, 0);
    });

    test('invalid request model cannot create an intent or dispatch', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('{}', 500);
      });
      expect(() => _intent(notes: ' '), throwsFormatException);
      expect(
        () => CropObservationCorrectionIntent.withIdempotencyKey(
          cropCycleId: 7,
          observationId: 18,
          request: _request(),
          idempotencyKey: 'bad',
        ),
        throwsFormatException,
      );
      expect(calls, 0);
      expect(fixture.session.isVerified, isTrue);
    });
  });

  group('authoritative validation', () {
    test(
      'POST identity and normalized payload mismatches are ambiguous',
      () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          final json = _correctionJson(31);
          switch (calls) {
            case 1:
              json['observation_id'] = 19;
            case 2:
              json['supersedes_correction_id'] = 30;
            case 3:
              json['notes'] = 'Different';
            case 4:
              json['reason'] = 'Different';
            case 5:
              json['category'] = 'soil';
            case 6:
              json['observation_date'] = '2026-12-01';
          }
          return http.Response(jsonEncode(json), 201);
        });
        for (var index = 0; index < 6; index += 1) {
          await expectLater(
            fixture.service.createCorrection(_intent()),
            _ambiguous(),
          );
        }
        expect(calls, 6);
      },
    );

    test(
      'malformed history, wrong parents, and mixed entries fail closed',
      () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          final body = switch (calls) {
            1 => {'items': <Object>[]},
            2 =>
              _history()..['original'] = (_original()..['crop_cycle_id'] = 8),
            3 =>
              _history()..['latest'] = (_latestOriginal()..['source'] = 'bad'),
            _ => _history(
              corrections: [
                _correctionJson(31),
                {'id': 32},
              ],
            ),
          };
          return http.Response(jsonEncode(body), 200);
        });
        for (var index = 0; index < 4; index += 1) {
          await expectLater(
            fixture.service.getCorrectionHistory(7, 18),
            _failure(CropObservationCorrectionFailureType.invalidResponse),
          );
        }
      },
    );

    test('wrong echoed limit or offset is invalid', () async {
      final fixture = await _fixture(
        (_) async =>
            http.Response(jsonEncode(_history(limit: 99, offset: 1)), 200),
      );
      await expectLater(
        fixture.service.getCorrectionHistory(7, 18),
        _failure(CropObservationCorrectionFailureType.invalidResponse),
      );
    });
  });

  group('status and transport mapping', () {
    test('GET maps 404, 422, 500, and unexpected success', () async {
      for (final entry in [
        (404, CropObservationCorrectionFailureType.notFound),
        (422, CropObservationCorrectionFailureType.validation),
        (500, CropObservationCorrectionFailureType.server),
        (206, CropObservationCorrectionFailureType.invalidResponse),
      ]) {
        final fixture = await _fixture(
          (_) async =>
              http.Response('{"detail":"private backend data"}', entry.$1),
        );
        await expectLater(
          fixture.service.getCorrectionHistory(7, 18),
          throwsA(
            isA<CropObservationCorrectionException>()
                .having((error) => error.type, 'type', entry.$2)
                .having(
                  (error) => error.message,
                  'message',
                  isNot(contains('private')),
                ),
          ),
        );
      }
    });

    test('POST maps 401, 404, 409, and 422 as definite', () async {
      for (final entry in [
        (401, CropObservationCorrectionFailureType.unauthorized),
        (404, CropObservationCorrectionFailureType.notFound),
        (409, CropObservationCorrectionFailureType.conflict),
        (422, CropObservationCorrectionFailureType.validation),
      ]) {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return http.Response('{"detail":"raw secret"}', entry.$1);
        });
        await expectLater(
          fixture.service.createCorrection(_intent()),
          throwsA(
            isA<CropObservationCorrectionException>()
                .having((error) => error.type, 'type', entry.$2)
                .having(
                  (error) => error.message,
                  'message',
                  isNot(contains('secret')),
                ),
          ),
        );
        expect(calls, 1);
      }
    });

    test('GET network and timeout remain read failures', () async {
      final network = await _fixture(
        (request) async => throw http.ClientException('private', request.url),
      );
      await expectLater(
        network.service.getCorrectionHistory(7, 18),
        _failure(CropObservationCorrectionFailureType.network),
      );
      final timeout = await _fixture(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 1),
      );
      await expectLater(
        timeout.service.getCorrectionHistory(7, 18),
        _failure(CropObservationCorrectionFailureType.timeout),
      );
    });
  });

  group('POST uncertainty and non-replay', () {
    for (final status in [200, 202, 500, 503]) {
      test('HTTP $status is ambiguous and dispatched once', () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return http.Response(jsonEncode(_correctionJson(31)), status);
        });
        final intent = _intent();
        await expectLater(
          fixture.service.createCorrection(intent),
          _ambiguous(intent),
        );
        expect(calls, 1);
      });
    }

    test(
      'malformed 201, network error, and timeout are ambiguous once',
      () async {
        final handlers = <MockClientHandler>[
          (_) async => http.Response('not-json', 201),
          (request) async =>
              throw http.ClientException('private token', request.url),
          (_) => Completer<http.Response>().future,
        ];
        for (final handler in handlers) {
          var calls = 0;
          final fixture = await _fixture((request) {
            calls += 1;
            return handler(request);
          }, timeout: const Duration(milliseconds: 1));
          await expectLater(
            fixture.service.createCorrection(_intent()),
            _ambiguous(),
          );
          expect(calls, 1);
        }
      },
    );

    test('POST 401 never refreshes or replays', () async {
      var posts = 0;
      var refreshes = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshes += 1;
          return _refreshResponse();
        }
        posts += 1;
        return http.Response('{}', 401);
      });
      await expectLater(
        fixture.service.createCorrection(_intent()),
        _failure(CropObservationCorrectionFailureType.unauthorized),
      );
      expect((posts, refreshes), (1, 0));
    });
  });

  group('authentication and generation safety', () {
    test('missing session fails before dispatch', () async {
      var calls = 0;
      final client = ApiClient(
        client: MockClient((_) async {
          calls += 1;
          return http.Response('{}', 500);
        }),
      );
      final service = CropObservationCorrectionService(
        apiClient: client,
        session: AuthSession(tokenStore: MemoryAuthTokenStore()),
        authService: AuthService(client),
      );
      await expectLater(
        service.getCorrectionHistory(7, 18),
        _failure(CropObservationCorrectionFailureType.unauthorized),
      );
      await expectLater(
        service.createCorrection(_intent()),
        _failure(CropObservationCorrectionFailureType.unauthorized),
      );
      expect(calls, 0);
    });

    test('expired access refreshes before POST and sends once', () async {
      var posts = 0;
      final now = DateTime.utc(2026, 12, 3, 12);
      final fixture = await _fixture(
        (request) async {
          if (request.url.path.endsWith('/refresh')) return _refreshResponse();
          posts += 1;
          expect(request.headers['authorization'], 'Bearer access-b');
          return http.Response(jsonEncode(_correctionJson(31)), 201);
        },
        now: now,
        accessLifetime: const Duration(seconds: 1),
      );
      await fixture.service.createCorrection(_intent());
      expect(posts, 1);
    });

    test('GET 401 refreshes once and retries with new token', () async {
      var gets = 0;
      var refreshes = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshes += 1;
          return _refreshResponse();
        }
        gets += 1;
        if (gets == 1) return http.Response('{}', 401);
        expect(request.headers['authorization'], 'Bearer access-b');
        return http.Response(jsonEncode(_history()), 200);
      });
      await fixture.service.getCorrectionHistory(7, 18);
      expect((gets, refreshes), (2, 1));
    });

    test('terminal second GET 401 has no retry loop', () async {
      var gets = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) return _refreshResponse();
        gets += 1;
        return http.Response('{}', 401);
      });
      await expectLater(
        fixture.service.getCorrectionHistory(7, 18),
        _failure(CropObservationCorrectionFailureType.unauthorized),
      );
      expect(gets, 2);
    });

    for (final operation in ['GET', 'POST']) {
      test('logout during $operation discards delayed response', () async {
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          if (request.url.path.endsWith('/logout')) {
            return Future.value(http.Response('', 204));
          }
          if (!started.isCompleted) started.complete();
          return response.future;
        });
        final pending = operation == 'GET'
            ? fixture.service.getCorrectionHistory(7, 18)
            : fixture.service.createCorrection(_intent());
        final expectation = expectLater(
          pending,
          _failure(CropObservationCorrectionFailureType.staleSession),
        );
        await started.future;
        await fixture.session.logout(fixture.authService);
        response.complete(
          http.Response(
            jsonEncode(operation == 'GET' ? _history() : _correctionJson(31)),
            operation == 'GET' ? 200 : 201,
          ),
        );
        await expectation;
      });
    }

    test(
      'account replacement during POST uses no replacement credential',
      () async {
        var posts = 0;
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          posts += 1;
          expect(request.headers['authorization'], 'Bearer access-a');
          started.complete();
          return response.future;
        });
        final pending = fixture.service.createCorrection(_intent());
        final expectation = expectLater(
          pending,
          _failure(CropObservationCorrectionFailureType.staleSession),
        );
        await started.future;
        await fixture.session.establishVerified(
          _tokens('replacement'),
          _profile(99),
        );
        response.complete(http.Response(jsonEncode(_correctionJson(31)), 201));
        await expectation;
        expect(posts, 1);
      },
    );

    test('account replacement before GET refresh prevents replay', () async {
      var gets = 0;
      final first = Completer<http.Response>();
      final started = Completer<void>();
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) return _refreshResponse();
        gets += 1;
        started.complete();
        return first.future;
      });
      final pending = fixture.service.getCorrectionHistory(7, 18);
      final expectation = expectLater(
        pending,
        _failure(CropObservationCorrectionFailureType.staleSession),
      );
      await started.future;
      await fixture.session.establishVerified(
        _tokens('replacement'),
        _profile(99),
      );
      first.complete(http.Response('{}', 401));
      await expectation;
      expect(gets, 1);
    });
  });
}

const _key = '11111111-2222-4333-8444-555555555555';

CropObservationCorrectionIntent _intent({String notes = 'Corrected note'}) =>
    CropObservationCorrectionIntent.withIdempotencyKey(
      cropCycleId: 7,
      observationId: 18,
      request: _request(notes: notes),
      idempotencyKey: _key,
    );

CropObservationCorrectionCreate _request({String notes = 'Corrected note'}) =>
    CropObservationCorrectionCreate(
      supersedesCorrectionId: null,
      observationDate: DateTime.utc(2026, 11, 30),
      category: CropObservationCategory.growth,
      notes: notes,
      reason: 'Wrong date',
    );

Matcher _failure(CropObservationCorrectionFailureType type) => throwsA(
  isA<CropObservationCorrectionException>().having(
    (error) => error.type,
    'type',
    type,
  ),
);

Matcher _ambiguous([CropObservationCorrectionIntent? intent]) => throwsA(
  isA<CropObservationCorrectionException>()
      .having(
        (error) => error.type,
        'type',
        CropObservationCorrectionFailureType.ambiguousCreation,
      )
      .having(
        (error) => error.message,
        'message',
        contains('may have been saved'),
      )
      .having((error) => error.message, 'message', isNot(contains(_key)))
      .having(
        (error) => intent == null || identical(error.intent, intent),
        'intent',
        isTrue,
      ),
);

Future<_Fixture> _fixture(
  MockClientHandler handler, {
  DateTime? now,
  Duration accessLifetime = const Duration(minutes: 30),
  Duration timeout = const Duration(seconds: 1),
}) async {
  final clock = now ?? DateTime.utc(2026, 12, 3, 12);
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
    service: CropObservationCorrectionService(
      apiClient: client,
      session: session,
      authService: authService,
    ),
    session: session,
    authService: authService,
  );
}

Map<String, dynamic> _correctionJson(int id, {int? predecessor}) => {
  'id': id,
  'observation_id': 18,
  'supersedes_correction_id': predecessor,
  'observation_date': '2026-11-30',
  'category': 'growth',
  'notes': 'Corrected note',
  'reason': 'Wrong date',
  'created_at': '2026-11-30T11:00:00Z',
};

Map<String, dynamic> _original() => {
  'id': 18,
  'crop_cycle_id': 7,
  'observation_date': '2026-11-20',
  'category': 'general',
  'notes': 'Original note',
  'created_at': '2026-11-20T10:00:00Z',
  'updated_at': '2026-11-20T10:00:00Z',
};

Map<String, dynamic> _latestOriginal() => {
  'source': 'original',
  'observation_id': 18,
  'correction_id': null,
  'crop_cycle_id': 7,
  'observation_date': '2026-11-20',
  'category': 'general',
  'notes': 'Original note',
  'created_at': '2026-11-20T10:00:00Z',
};

Map<String, dynamic> _latestCorrection(int id) => {
  'source': 'correction',
  'observation_id': 18,
  'correction_id': id,
  'crop_cycle_id': 7,
  'observation_date': '2026-11-30',
  'category': 'growth',
  'notes': 'Corrected note',
  'created_at': '2026-11-30T11:00:00Z',
};

Map<String, dynamic> _history({
  List<Object?> corrections = const [],
  Map<String, dynamic>? latest,
  int limit = 100,
  int offset = 0,
}) => {
  'original': _original(),
  'corrections': corrections,
  'latest': latest ?? _latestOriginal(),
  'limit': limit,
  'offset': offset,
};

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
  issuedAt: DateTime.utc(2026, 12, 3, 12),
  expiresIn: const Duration(minutes: 30),
  refreshExpiresIn: const Duration(days: 7),
);

UserProfile _profile(int id, {DateTime? now}) => UserProfile(
  id: id,
  name: 'Farmer $id',
  email: 'farmer$id@example.com',
  preferredLanguage: 'English',
  isActive: true,
  createdAt: now ?? DateTime.utc(2026, 12, 3, 12),
);

class _Fixture {
  const _Fixture({
    required this.service,
    required this.session,
    required this.authService,
  });
  final CropObservationCorrectionService service;
  final AuthSession session;
  final AuthService authService;
}
