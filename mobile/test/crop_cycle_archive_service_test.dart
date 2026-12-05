import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_cycle_archive_service.dart';
import 'package:agrocrew/features/crops/data/models/crop_cycle_archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('HTTP and success', () {
    test('archive PUT sends exact path/body/auth and no UUID header', () async {
      var calls = 0;
      final fixture = await _fixture((request) async {
        calls += 1;
        expect(request.method, 'PUT');
        expect(request.url.path, '/api/v1/crops/7/archive');
        expect(jsonDecode(request.body), {'expected_version': 1});
        expect(request.headers['authorization'], 'Bearer access-a');
        expect(request.headers['content-type'], 'application/json');
        expect(
          request.headers.keys.map((key) => key.toLowerCase()),
          isNot(contains('idempotency-key')),
        );
        return _response(version: 2, archived: true);
      });
      final result = await fixture.service.archiveCropCycle(_archiveIntent());
      expect(result.isArchived, isTrue);
      expect(result.version, 2);
      expect(result.cropCycleId, 7);
      expect(result.archivedAt, DateTime.utc(2026, 12, 2, 10, 30));
      expect(calls, 1);
    });

    test('restore DELETE preserves the required exact JSON body', () async {
      var calls = 0;
      final fixture = await _fixture((request) async {
        calls += 1;
        expect(request.method, 'DELETE');
        expect(request.url.path, '/api/v1/crops/7/archive');
        expect(jsonDecode(request.body), {'expected_version': 2});
        expect(request.headers['authorization'], 'Bearer access-a');
        expect(request.headers['content-type'], 'application/json');
        return _response(version: 3, archived: false);
      });
      final result = await fixture.service.restoreCropCycle(_restoreIntent());
      expect(result.isArchived, isFalse);
      expect(result.version, 3);
      expect(calls, 1);
    });

    test('archive and restore current-state no-ops preserve version', () async {
      final fixture = await _fixture((request) async {
        final archive = request.method == 'PUT';
        return _response(version: archive ? 2 : 1, archived: archive);
      });
      final archived = _snapshot(version: 2, archived: true);
      final unarchived = _snapshot(version: 1, archived: false);
      expect(
        (await fixture.service.archiveCropCycle(
          CropCycleArchiveIntent.archive(archived),
        )).version,
        2,
      );
      expect(
        (await fixture.service.restoreCropCycle(
          CropCycleArchiveIntent.restore(unarchived),
        )).version,
        1,
      );
    });

    test('action-specific methods reject accidental intent reuse', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return _response(version: 2, archived: true);
      });
      await expectLater(
        fixture.service.restoreCropCycle(_archiveIntent()),
        _failure(CropCycleArchiveFailureType.validation),
      );
      await expectLater(
        fixture.service.archiveCropCycle(_restoreIntent()),
        _failure(CropCycleArchiveFailureType.validation),
      );
      expect(calls, 0);
    });

    test('detail GET uses authoritative URL and verifies identity', () async {
      final fixture = await _fixture((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/crops/7');
        return _response(version: 2, archived: true);
      });
      final result = await fixture.service.getLifecycleSnapshot(7);
      expect(
        (result.cropCycleId, result.version, result.isArchived),
        (7, 2, true),
      );
    });

    test('list sends explicit partition, farm, and pagination query', () async {
      final fixture = await _fixture((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/crops');
        expect(request.url.queryParameters, {
          'archived': 'true',
          'limit': '20',
          'offset': '40',
          'farm_id': '3',
        });
        return http.Response(
          jsonEncode([_json(id: 7, version: 2, archived: true)]),
          200,
        );
      });
      final result = await fixture.service.listByArchiveState(
        archived: true,
        farmId: 3,
        limit: 20,
        offset: 40,
      );
      expect(result.single.cropCycleId, 7);
    });

    test(
      'list validates pagination and optional farm before dispatch',
      () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return http.Response('[]', 200);
        });
        for (final call in <Future<Object?> Function()>[
          () => fixture.service.listByArchiveState(archived: false, limit: 0),
          () => fixture.service.listByArchiveState(archived: false, limit: 101),
          () => fixture.service.listByArchiveState(archived: false, offset: -1),
          () => fixture.service.listByArchiveState(archived: false, farmId: 0),
        ]) {
          await expectLater(
            call(),
            _failure(CropCycleArchiveFailureType.validation),
          );
        }
        expect(calls, 0);
      },
    );
  });

  group('invalid responses and uncertainty', () {
    test(
      'mutation inconsistencies are ambiguous and preserve intent',
      () async {
        final cases = <http.Response>[
          _response(id: 8, version: 2, archived: true),
          _response(version: 1, archived: true),
          _response(version: 2, archived: false),
          http.Response('{', 200),
          http.Response('{}', 201),
          http.Response('{"detail":"private"}', 500),
          http.Response('{"detail":"private"}', 503),
        ];
        for (final response in cases) {
          var calls = 0;
          final fixture = await _fixture((_) async {
            calls += 1;
            return response;
          });
          final intent = _archiveIntent();
          await expectLater(
            fixture.service.archiveCropCycle(intent),
            throwsA(
              isA<CropCycleArchiveException>()
                  .having(
                    (error) => error.type,
                    'type',
                    CropCycleArchiveFailureType.ambiguousMutation,
                  )
                  .having((error) => error.intent, 'intent', same(intent)),
            ),
          );
          expect(calls, 1);
        }
      },
    );

    test(
      'missing version and invalid timestamp are ambiguous after PUT',
      () async {
        final missing = _json(version: 2, archived: true)..remove('version');
        final invalid = _json(version: 2, archived: true)
          ..['archived_at'] = 'not-a-time';
        for (final body in [missing, invalid]) {
          final fixture = await _fixture(
            (_) async => http.Response(jsonEncode(body), 200),
          );
          await expectLater(
            fixture.service.archiveCropCycle(_archiveIntent()),
            _failure(CropCycleArchiveFailureType.ambiguousMutation),
          );
        }
      },
    );

    test(
      'mixed, wrong-partition, duplicate, and malformed lists fail wholly',
      () async {
        final pages = <Object?>[
          [
            _json(id: 7),
            {'id': 8},
          ],
          [_json(id: 7, archived: true, version: 2)],
          [_json(id: 7), _json(id: 7)],
          {'not': 'a list'},
        ];
        for (final page in pages) {
          final fixture = await _fixture(
            (_) async => http.Response(jsonEncode(page), 200),
          );
          await expectLater(
            fixture.service.listByArchiveState(archived: false),
            _failure(CropCycleArchiveFailureType.invalidResponse),
          );
        }
      },
    );

    test('definite mutation rejections preserve typed status', () async {
      final expected = {
        401: CropCycleArchiveFailureType.unauthorized,
        404: CropCycleArchiveFailureType.notFound,
        409: CropCycleArchiveFailureType.conflict,
        422: CropCycleArchiveFailureType.validation,
      };
      for (final entry in expected.entries) {
        final fixture = await _fixture(
          (_) async => http.Response('{"detail":"private"}', entry.key),
        );
        await expectLater(
          fixture.service.archiveCropCycle(_archiveIntent()),
          _failure(entry.value),
        );
      }
    });

    test(
      'timeout, connection loss, and unexpected exception are ambiguous once',
      () async {
        for (final handler in <MockClientHandler>[
          (_) async {
            await Completer<http.Response>().future;
            throw StateError('unreachable');
          },
          (_) async => throw http.ClientException('private endpoint'),
          (_) async => throw StateError('private details'),
        ]) {
          var calls = 0;
          final fixture = await _fixture((request) {
            calls += 1;
            return handler(request);
          }, timeout: const Duration(milliseconds: 1));
          await expectLater(
            fixture.service.restoreCropCycle(_restoreIntent()),
            _failure(CropCycleArchiveFailureType.ambiguousMutation),
          );
          expect(calls, 1);
        }
      },
    );

    test(
      'authoritative inspection is separate and failed GET stays failed',
      () async {
        var calls = 0;
        final fixture = await _fixture((request) async {
          calls += 1;
          if (calls == 1) throw http.ClientException('lost');
          if (calls == 2) return _response(version: 2, archived: true);
          return http.Response('{"detail":"private"}', 500);
        });
        await expectLater(
          fixture.service.archiveCropCycle(_archiveIntent()),
          _failure(CropCycleArchiveFailureType.ambiguousMutation),
        );
        final inspected = await fixture.service.getLifecycleSnapshot(7);
        expect((inspected.version, inspected.isArchived), (2, true));
        await expectLater(
          fixture.service.getLifecycleSnapshot(7),
          _failure(CropCycleArchiveFailureType.server),
        );
        expect(calls, 3);
      },
    );
  });

  group('authentication and session generation', () {
    test('missing authentication fails before dispatch', () async {
      var calls = 0;
      final client = ApiClient(
        client: MockClient((_) async {
          calls += 1;
          return http.Response('{}', 200);
        }),
      );
      final session = AuthSession(tokenStore: MemoryAuthTokenStore());
      final service = CropCycleArchiveService(
        apiClient: client,
        session: session,
        authService: AuthService(client),
      );
      await expectLater(
        service.getLifecycleSnapshot(7),
        _failure(CropCycleArchiveFailureType.authenticationUnavailable),
      );
      expect(calls, 0);
    });

    test('expiring access refreshes before mutation dispatch', () async {
      final paths = <String>[];
      final fixture = await _fixture((request) async {
        paths.add(request.url.path);
        if (request.url.path.endsWith('/refresh')) return _refreshResponse();
        expect(request.headers['authorization'], 'Bearer access-b');
        return _response(version: 2, archived: true);
      }, accessLifetime: Duration.zero);
      await fixture.service.archiveCropCycle(_archiveIntent());
      expect(paths, ['/api/v1/auth/refresh', '/api/v1/crops/7/archive']);
    });

    test('GET 401 refreshes and retries once; terminal 401 stops', () async {
      for (final succeeds in [true, false]) {
        var gets = 0;
        var refreshes = 0;
        final fixture = await _fixture((request) async {
          if (request.url.path.endsWith('/refresh')) {
            refreshes += 1;
            return _refreshResponse();
          }
          gets += 1;
          if (gets == 1 || !succeeds) return http.Response('{}', 401);
          expect(request.headers['authorization'], 'Bearer access-b');
          return _response(version: 1, archived: false);
        });
        if (succeeds) {
          expect((await fixture.service.getLifecycleSnapshot(7)).version, 1);
        } else {
          await expectLater(
            fixture.service.getLifecycleSnapshot(7),
            _failure(CropCycleArchiveFailureType.unauthorized),
          );
        }
        expect((gets, refreshes), (2, 1));
      }
    });

    test('PUT and DELETE 401 are never retried', () async {
      for (final archive in [true, false]) {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return http.Response('{}', 401);
        });
        final operation = archive
            ? fixture.service.archiveCropCycle(_archiveIntent())
            : fixture.service.restoreCropCycle(_restoreIntent());
        await expectLater(
          operation,
          _failure(CropCycleArchiveFailureType.unauthorized),
        );
        expect(calls, 1);
      }
    });

    for (final action in [
      CropCycleArchiveAction.archive,
      CropCycleArchiveAction.restore,
    ]) {
      test('logout during ${action.name} discards the late response', () async {
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          if (request.url.path.endsWith('/logout')) {
            return Future.value(http.Response('', 204));
          }
          started.complete();
          return response.future;
        });
        final pending = action == CropCycleArchiveAction.archive
            ? fixture.service.archiveCropCycle(_archiveIntent())
            : fixture.service.restoreCropCycle(_restoreIntent());
        final expectation = expectLater(
          pending,
          _failure(CropCycleArchiveFailureType.staleSession),
        );
        await started.future;
        await fixture.session.logout(fixture.authService);
        response.complete(
          action == CropCycleArchiveAction.archive
              ? _response(version: 2, archived: true)
              : _response(version: 3, archived: false),
        );
        await expectation;
      });
    }

    test(
      'account replacement discards late GET and mutation responses',
      () async {
        for (final mutation in [false, true]) {
          final response = Completer<http.Response>();
          final started = Completer<void>();
          final fixture = await _fixture((_) {
            started.complete();
            return response.future;
          });
          final pending = mutation
              ? fixture.service.archiveCropCycle(_archiveIntent())
              : fixture.service.getLifecycleSnapshot(7);
          final expectation = expectLater(
            pending,
            _failure(CropCycleArchiveFailureType.staleSession),
          );
          await started.future;
          await fixture.session.establishVerified(
            _tokens('new-access'),
            _profile(99),
          );
          response.complete(
            mutation
                ? _response(version: 2, archived: true)
                : _response(version: 1, archived: false),
          );
          await expectation;
          expect(fixture.session.accessToken, 'new-access');
        }
      },
    );

    test(
      'account replacement before GET retry prevents credential reuse',
      () async {
        var calls = 0;
        final first = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) async {
          if (request.url.path.endsWith('/refresh')) return _refreshResponse();
          calls += 1;
          started.complete();
          return first.future;
        });
        final pending = fixture.service.getLifecycleSnapshot(7);
        final expectation = expectLater(
          pending,
          _failure(CropCycleArchiveFailureType.staleSession),
        );
        await started.future;
        await fixture.session.establishVerified(
          _tokens('replacement'),
          _profile(99),
        );
        first.complete(http.Response('{}', 401));
        await expectation;
        expect(calls, 1);
      },
    );
  });
}

Matcher _failure(CropCycleArchiveFailureType type) => throwsA(
  isA<CropCycleArchiveException>().having((error) => error.type, 'type', type),
);

CropCycleArchiveIntent _archiveIntent() =>
    CropCycleArchiveIntent.archive(_snapshot(version: 1, archived: false));

CropCycleArchiveIntent _restoreIntent() =>
    CropCycleArchiveIntent.restore(_snapshot(version: 2, archived: true));

CropCycleArchiveSnapshot _snapshot({
  required int version,
  required bool archived,
}) => CropCycleArchiveSnapshot.fromJson(
  _json(version: version, archived: archived),
);

Map<String, dynamic> _json({
  int id = 7,
  int version = 1,
  bool archived = false,
}) => {
  'id': id,
  'farm_id': 3,
  'crop_type': 'Rice',
  'variety': null,
  'planting_date': '2026-10-01',
  'expected_harvest_date': null,
  'status': 'planned',
  'plant_count': null,
  'notes': null,
  'created_at': '2026-10-01T10:00:00Z',
  'updated_at': '2026-12-02T10:30:00Z',
  'version': version,
  'archived_at': archived ? '2026-12-02T10:30:00Z' : null,
};

http.Response _response({
  int id = 7,
  required int version,
  required bool archived,
}) => http.Response(
  jsonEncode(_json(id: id, version: version, archived: archived)),
  200,
);

Future<_Fixture> _fixture(
  MockClientHandler handler, {
  Duration timeout = const Duration(seconds: 1),
  Duration accessLifetime = const Duration(minutes: 30),
}) async {
  final now = DateTime.utc(2026, 12, 5, 12);
  final client = ApiClient(client: MockClient(handler), timeout: timeout);
  final auth = AuthService(client, clock: () => now);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => now,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'access-a',
      refreshToken: 'refresh-a',
      issuedAt: now,
      expiresIn: accessLifetime,
      refreshExpiresIn: const Duration(days: 7),
    ),
    _profile(7),
  );
  return _Fixture(
    service: CropCycleArchiveService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
    session: session,
    authService: auth,
  );
}

LoginResponse _tokens(String access) => LoginResponse(
  accessToken: access,
  refreshToken: 'new-refresh',
  issuedAt: DateTime.utc(2026, 12, 5, 12),
  expiresIn: const Duration(minutes: 30),
  refreshExpiresIn: const Duration(days: 7),
);

UserProfile _profile(int id) => UserProfile(
  id: id,
  name: 'Farmer $id',
  email: 'farmer$id@example.com',
  preferredLanguage: 'English',
  isActive: true,
  createdAt: DateTime.utc(2026, 12, 1),
);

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

class _Fixture {
  const _Fixture({
    required this.service,
    required this.session,
    required this.authService,
  });
  final CropCycleArchiveService service;
  final AuthSession session;
  final AuthService authService;
}
