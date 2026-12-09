import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_cycle_archive_service.dart';
import 'package:agrocrew/features/crops/data/crop_observation_correction_service.dart';
import 'package:agrocrew/features/crops/data/models/crop_cycle_archive.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation_correction.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';

import 'crop_observation_flow_test.dart' as observation_flow;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('production Observation integration', observation_flow.main);

  test(
    'stateful correction chain and lifecycle contracts stay coherent',
    () async {
      final transport = _LifecycleTransport();
      final fixture = await _fixture(transport.handle);
      addTearDown(fixture.close);

      final original = await fixture.archive.getLifecycleSnapshot(31);
      expect(original.version, 3);
      expect(original.isArchived, isFalse);
      expect(original.cropCycle.status.wireValue, 'active');

      final firstIntent = CropObservationCorrectionIntent.withIdempotencyKey(
        cropCycleId: 31,
        observationId: 71,
        idempotencyKey: '11111111-1111-4111-8111-111111111111',
        request: CropObservationCorrectionCreate(
          supersedesCorrectionId: null,
          observationDate: DateTime.utc(2026, 11, 29),
          category: CropObservationCategory.growth,
          notes: '  Corrected Tamil தமிழ் and Sinhala සිංහල  ',
          reason: '  Farmer verified ✓  ',
        ),
      );
      final first = await fixture.corrections.createCorrection(firstIntent);
      expect(first.id, 801);
      expect(first.supersedesCorrectionId, isNull);

      final secondIntent = CropObservationCorrectionIntent.withIdempotencyKey(
        cropCycleId: 31,
        observationId: 71,
        idempotencyKey: '22222222-2222-4222-8222-222222222222',
        request: CropObservationCorrectionCreate(
          supersedesCorrectionId: first.id,
          observationDate: DateTime.utc(2026, 11, 30),
          category: CropObservationCategory.soil,
          notes: 'Authoritative correction B',
          reason: 'Second field verification',
        ),
      );
      final second = await fixture.corrections.createCorrection(secondIntent);
      expect(second.id, 802);
      expect(second.supersedesCorrectionId, 801);

      final history = await fixture.corrections.getCorrectionHistory(31, 71);
      expect(history.original.notes, 'Original immutable observation');
      expect(history.corrections.map((item) => item.id), [801, 802]);
      expect(history.latest.correctionId, 802);
      expect(history.latest.notes, 'Authoritative correction B');

      final archived = await fixture.archive.archiveCropCycle(
        CropCycleArchiveIntent.archive(original),
      );
      expect(archived.version, 4);
      expect(archived.isArchived, isTrue);
      expect(archived.cropCycle.status.wireValue, 'active');

      final restored = await fixture.archive.restoreCropCycle(
        CropCycleArchiveIntent.restore(archived),
      );
      expect(restored.version, 5);
      expect(restored.isArchived, isFalse);
      expect(restored.cropCycle.status.wireValue, 'active');

      expect(transport.correctionPosts, 2);
      expect(transport.lifecycleMutations, 2);
      expect(transport.idempotencyKeys, [
        '11111111-1111-4111-8111-111111111111',
        '22222222-2222-4222-8222-222222222222',
      ]);
      expect(transport.lifecycleIdempotencyHeaders, everyElement(isNull));
      expect(transport.lifecycleBodies, [
        {'expected_version': 3},
        {'expected_version': 4},
      ]);
      expect(
        transport.requests.every(
          (request) =>
              request.headers['authorization'] == 'Bearer lifecycle-token',
        ),
        isTrue,
      );
      expect(
        transport.mutations.every(
          (request) => request.headers['content-type'] == 'application/json',
        ),
        isTrue,
      );
    },
  );
}

Future<_Fixture> _fixture(MockClientHandler handler) async {
  final now = DateTime.utc(2026, 12, 9, 10);
  final client = ApiClient(client: MockClient(handler));
  final auth = AuthService(client, clock: () => now);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => now,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'lifecycle-token',
      refreshToken: 'lifecycle-refresh',
      issuedAt: now,
      expiresIn: const Duration(minutes: 30),
      refreshExpiresIn: const Duration(days: 7),
    ),
    UserProfile(
      id: 29,
      name: 'Synthetic Lifecycle Farmer',
      email: 'lifecycle@example.test',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: DateTime.utc(2026, 1, 1),
    ),
  );
  return _Fixture(
    client: client,
    session: session,
    archive: CropCycleArchiveService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
    corrections: CropObservationCorrectionService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
  );
}

class _LifecycleTransport {
  final requests = <http.Request>[];
  final mutations = <http.Request>[];
  final idempotencyKeys = <String?>[];
  final lifecycleIdempotencyHeaders = <String?>[];
  final lifecycleBodies = <Map<String, Object?>>[];
  final corrections = <Map<String, Object?>>[];
  var version = 3;
  var archived = false;
  var correctionPosts = 0;
  var lifecycleMutations = 0;

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final path = request.url.path;
    if (path == '/api/v1/crops/31' && request.method == 'GET') {
      return _json(_crop());
    }
    if (path == '/api/v1/crops/31/archive' &&
        (request.method == 'PUT' || request.method == 'DELETE')) {
      mutations.add(request);
      lifecycleMutations += 1;
      lifecycleIdempotencyHeaders.add(request.headers['idempotency-key']);
      final body = _body(request);
      lifecycleBodies.add(body);
      if (body['expected_version'] != version) {
        return _json({'detail': 'stale'}, status: 409);
      }
      archived = request.method == 'PUT';
      version += 1;
      return _json(_crop());
    }
    if (path == '/api/v1/crops/31/observations/71/corrections' &&
        request.method == 'POST') {
      mutations.add(request);
      correctionPosts += 1;
      idempotencyKeys.add(request.headers['idempotency-key']);
      final body = _body(request);
      expect(body.keys.toSet(), {
        'supersedes_correction_id',
        'observation_date',
        'category',
        'notes',
        'reason',
      });
      final id = 800 + correctionPosts;
      final correction = <String, Object?>{
        'id': id,
        'observation_id': 71,
        ...body,
        // Deliberately reverse timestamps: predecessor links and the server's
        // latest field, not timestamps, establish authority.
        'created_at': correctionPosts == 1
            ? '2026-12-09T12:00:00Z'
            : '2026-12-09T11:00:00Z',
      };
      corrections.add(correction);
      return _json(correction, status: 201);
    }
    if (path == '/api/v1/crops/31/observations/71/corrections' &&
        request.method == 'GET') {
      return _json({
        'original': _observation(),
        'corrections': corrections,
        'latest': {
          'source': 'correction',
          'observation_id': 71,
          'correction_id': 802,
          'crop_cycle_id': 31,
          'observation_date': '2026-11-30',
          'category': 'soil',
          'notes': 'Authoritative correction B',
          'created_at': '2026-12-09T11:00:00Z',
        },
        'limit': 100,
        'offset': 0,
      });
    }
    return _json({'detail': 'not found'}, status: 404);
  }

  Map<String, Object?> _crop() => {
    'id': 31,
    'farm_id': 4,
    'crop_type': 'Tomato',
    'variety': 'Roma',
    'planting_date': '2026-11-01',
    'expected_harvest_date': '2027-02-01',
    'status': 'active',
    'plant_count': 30,
    'notes': 'Synthetic lifecycle crop',
    'archived_at': archived ? '2026-12-09T10:30:00Z' : null,
    'version': version,
    'created_at': '2026-11-01T10:00:00Z',
    'updated_at': '2026-12-09T10:30:00Z',
  };
}

Map<String, Object?> _observation() => {
  'id': 71,
  'crop_cycle_id': 31,
  'observation_date': '2026-11-28',
  'category': 'general',
  'notes': 'Original immutable observation',
  'created_at': '2026-11-28T10:00:00Z',
  'updated_at': '2026-11-28T10:00:00Z',
};

Map<String, Object?> _body(http.Request request) =>
    (jsonDecode(request.body) as Map<String, dynamic>).cast<String, Object?>();

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

class _Fixture {
  const _Fixture({
    required this.client,
    required this.session,
    required this.archive,
    required this.corrections,
  });

  final ApiClient client;
  final AuthSession session;
  final CropCycleArchiveService archive;
  final CropObservationCorrectionService corrections;

  void close() {
    session.dispose();
    client.close();
  }
}
