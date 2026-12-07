import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_cycle_archive_service.dart';
import 'package:agrocrew/features/crops/data/crop_cycle_service.dart';
import 'package:agrocrew/features/crops/data/crop_observation_service.dart';
import 'package:agrocrew/features/crops/presentation/crop_cycle_details_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observations_screen.dart';
import 'package:agrocrew/features/crops/presentation/my_crop_cycles_screen.dart';
import 'package:agrocrew/features/farms/data/farm_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'defaults to Active and switches to explicit Archived partition',
    (tester) async {
      final archivedValues = <String>[];
      final fixture = await _fixture((request) async {
        if (request.url.path == '/api/v1/farms') return _response([]);
        archivedValues.add(request.url.queryParameters['archived']!);
        final archived = request.url.queryParameters['archived'] == 'true';
        return _response([
          _crop(
            archived ? 2 : 1,
            archived: archived,
            version: archived ? 4 : 1,
          ),
        ]);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: MyCropCyclesScreen(
            cropCycleService: fixture.crops,
            cropCycleArchiveService: fixture.archive,
            farmService: fixture.farms,
            session: fixture.session,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(archivedValues, ['false']);
      expect(find.byKey(const Key('crop-cycle-card-1')), findsOneWidget);
      expect(find.byKey(const Key('add-crop-cycle-button')), findsOneWidget);

      await tester.tap(find.text('Archived'));
      await tester.pumpAndSettle();
      expect(archivedValues, ['false', 'true']);
      expect(find.byKey(const Key('crop-cycle-card-2')), findsOneWidget);
      expect(find.byKey(const Key('archived-crop-cycle-2')), findsOneWidget);
      expect(find.byKey(const Key('add-crop-cycle-button')), findsNothing);
    },
  );

  testWidgets('farm filter is preserved when changing archive partition', (
    tester,
  ) async {
    final cropQueries = <Map<String, String>>[];
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/farms') {
        return _response([_farm(3, 'North Farm')]);
      }
      cropQueries.add(request.url.queryParameters);
      return _response([]);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MyCropCyclesScreen(
          cropCycleService: fixture.crops,
          cropCycleArchiveService: fixture.archive,
          farmService: fixture.farms,
          session: fixture.session,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North Farm (Farm #3)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived'));
    await tester.pumpAndSettle();

    expect(cropQueries.last, containsPair('farm_id', '3'));
    expect(cropQueries.last, containsPair('archived', 'true'));
  });

  testWidgets('archived details are read-only and history remains available', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/crops/7');
      return _response(_crop(7, archived: true, version: 6));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CropCycleDetailsScreen(
          cropCycleService: fixture.crops,
          cropCycleArchiveService: fixture.archive,
          cropObservationService: fixture.observations,
          session: fixture.session,
          cropCycleId: 7,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('archived-crop-cycle-read-only')),
      findsOneWidget,
    );
    expect(find.text('Archived'), findsOneWidget);
    expect(find.text('6'), findsOneWidget);
    expect(find.byKey(const Key('edit-crop-cycle-button')), findsNothing);
    expect(find.byKey(const Key('delete-crop-cycle-button')), findsNothing);
    await _scrollToDetailsAction(tester, 'restore-crop-cycle-button');
    expect(find.byKey(const Key('restore-crop-cycle-button')), findsOneWidget);
    expect(find.byKey(const Key('crop-observations-button')), findsOneWidget);
  });

  testWidgets('Archive confirmation sends one exact versioned PUT', (
    tester,
  ) async {
    var putCalls = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: false, version: 3));
      }
      putCalls++;
      expect(request.method, 'PUT');
      expect(request.url.path, '/api/v1/crops/7/archive');
      expect(jsonDecode(request.body), {'expected_version': 3});
      expect(
        request.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('idempotency-key')),
      );
      return _response(_crop(7, archived: true, version: 4));
    });
    await _pumpDetails(tester, fixture);
    await _scrollToDetailsAction(tester, 'archive-crop-cycle-button');
    await tester.tap(find.byKey(const Key('archive-crop-cycle-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Existing observations'), findsOneWidget);
    await tester.tap(find.byKey(const Key('archive-crop-cycle-confirm')));
    await tester.pumpAndSettle();

    expect(putCalls, 1);
    await _scrollToDetailsAction(tester, 'restore-crop-cycle-button');
    expect(find.byKey(const Key('restore-crop-cycle-button')), findsOneWidget);
  });

  testWidgets('Restore confirmation sends required DELETE JSON body', (
    tester,
  ) async {
    var deleteCalls = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: true, version: 8));
      }
      deleteCalls++;
      expect(request.method, 'DELETE');
      expect(request.url.path, '/api/v1/crops/7/archive');
      expect(jsonDecode(request.body), {'expected_version': 8});
      return _response(_crop(7, archived: false, version: 9));
    });
    await _pumpDetails(tester, fixture);
    await _scrollToDetailsAction(tester, 'restore-crop-cycle-button');
    await tester.tap(find.byKey(const Key('restore-crop-cycle-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('restore-crop-cycle-confirm')));
    await tester.pumpAndSettle();

    expect(deleteCalls, 1);
    expect(find.byKey(const Key('archive-crop-cycle-button')), findsOneWidget);
  });

  testWidgets(
    'ambiguous Archive stays unconfirmed and requires fresh inspection',
    (tester) async {
      var gets = 0;
      final fixture = await _fixture((request) async {
        if (request.method == 'GET') {
          gets++;
          return _response(_crop(7, archived: false, version: 2));
        }
        return _response({'detail': 'private'}, status: 500);
      });
      await _pumpDetails(tester, fixture);
      await _scrollToDetailsAction(tester, 'archive-crop-cycle-button');
      await tester.tap(find.byKey(const Key('archive-crop-cycle-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('archive-crop-cycle-confirm')));
      await tester.pumpAndSettle();

      await tester.fling(
        find.byKey(const Key('crop-cycle-details-content')),
        const Offset(0, 1200),
        2000,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('crop-cycle-mutation-error')), findsOneWidget);
      expect(find.byKey(const Key('archive-crop-cycle-button')), findsNothing);
      expect(gets, 1);
      await _scrollToDetailsAction(tester, 'inspect-after-delete-button');
      await tester.tap(find.byKey(const Key('inspect-after-delete-button')));
      await tester.pumpAndSettle();
      expect(gets, 2);
      expect(
        find.byKey(const Key('archive-crop-cycle-button')),
        findsOneWidget,
      );
    },
  );

  testWidgets('archived Observation Timeline is readable and Add is hidden', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _response(_crop(7, archived: true, version: 2));
      }
      expect(request.url.path, '/api/v1/crops/7/observations');
      return _response([_observation(1)]);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CropObservationsScreen(
          cropCycleId: 7,
          observationService: fixture.observations,
          archiveService: fixture.archive,
          session: fixture.session,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('observation-1')), findsOneWidget);
    expect(
      find.byKey(const Key('archived-observations-read-only')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('add-observation-button')), findsNothing);
    expect(find.byKey(const Key('empty-add-observation-button')), findsNothing);
  });
}

Future<void> _pumpDetails(WidgetTester tester, _Fixture fixture) async {
  await tester.pumpWidget(
    MaterialApp(
      home: CropCycleDetailsScreen(
        cropCycleService: fixture.crops,
        cropCycleArchiveService: fixture.archive,
        session: fixture.session,
        cropCycleId: 7,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollToDetailsAction(WidgetTester tester, String key) async {
  await tester.scrollUntilVisible(
    find.byKey(Key(key)),
    350,
    scrollable: find
        .descendant(
          of: find.byKey(const Key('crop-cycle-details-content')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
}

class _Fixture {
  const _Fixture({
    required this.session,
    required this.crops,
    required this.archive,
    required this.farms,
    required this.observations,
  });

  final AuthSession session;
  final CropCycleService crops;
  final CropCycleArchiveService archive;
  final FarmService farms;
  final CropObservationService observations;
}

Future<_Fixture> _fixture(MockClientHandler handler) async {
  final now = DateTime.utc(2026, 12, 7, 12);
  final client = ApiClient(client: MockClient(handler));
  final auth = AuthService(client, clock: () => now);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => now,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'access-ui',
      refreshToken: 'refresh-ui',
      issuedAt: now,
      expiresIn: const Duration(hours: 1),
      refreshExpiresIn: const Duration(days: 1),
    ),
    UserProfile(
      id: 1,
      email: 'farmer@example.com',
      name: 'Farmer',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: now,
    ),
  );
  return _Fixture(
    session: session,
    crops: CropCycleService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
    archive: CropCycleArchiveService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
    farms: FarmService(apiClient: client, session: session, authService: auth),
    observations: CropObservationService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
  );
}

Map<String, Object?> _crop(
  int id, {
  required bool archived,
  required int version,
}) => {
  'id': id,
  'farm_id': 3,
  'crop_type': 'Tomato $id',
  'variety': 'Roma',
  'planting_date': '2026-11-03',
  'expected_harvest_date': '2027-01-10',
  'status': 'active',
  'plant_count': 10,
  'notes': 'North bed',
  'created_at': '2026-11-03T10:00:00Z',
  'updated_at': '2026-12-01T11:30:00Z',
  'version': version,
  'archived_at': archived ? '2026-12-02T10:30:00Z' : null,
};

Map<String, Object?> _farm(int id, String name) => {
  'id': id,
  'user_id': 1,
  'name': name,
  'latitude': null,
  'longitude': null,
  'area_value': null,
  'area_unit': null,
  'notes': null,
  'created_at': '2026-11-01T10:00:00Z',
  'updated_at': '2026-11-01T10:00:00Z',
};

Map<String, Object?> _observation(int id) => {
  'id': id,
  'crop_cycle_id': 7,
  'observation_date': '2026-12-01',
  'category': 'growth',
  'notes': 'Healthy leaves',
  'created_at': '2026-12-01T10:00:00Z',
  'updated_at': '2026-12-01T10:00:00Z',
};

http.Response _response(Object value, {int status = 200}) => http.Response(
  jsonEncode(value),
  status,
  headers: const {'content-type': 'application/json'},
);
