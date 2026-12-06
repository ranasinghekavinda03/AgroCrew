import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_cycle_archive_service.dart';
import 'package:agrocrew/features/crops/data/crop_observation_correction_service.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation_correction.dart';
import 'package:agrocrew/features/crops/presentation/add_crop_observation_correction_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observation_correction_history_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _uuid = '123e4567-e89b-42d3-a456-426614174000';

void main() {
  testWidgets('original-only authoritative history is explicit', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      if (request.url.path.endsWith('/corrections')) {
        expect(request.url.queryParameters, {'limit': '20', 'offset': '0'});
        return _jsonResponse(_history());
      }
      return _jsonResponse(_cropCycle());
    });

    await _pumpHistory(tester, fixture);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('correction-original-card')), findsOneWidget);
    expect(find.byKey(const Key('correction-latest-card')), findsOneWidget);
    expect(find.text('Original'), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('correction-history-content')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('correction-history-empty')), findsOneWidget);
    expect(find.byKey(const Key('create-correction-button')), findsOneWidget);
  });

  testWidgets('independent latest may be outside the loaded page', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      if (request.url.path.endsWith('/corrections')) {
        return _jsonResponse(
          _history(
            corrections: [_correction(31)],
            latest: _latestCorrection(99, notes: 'Latest outside page'),
          ),
        );
      }
      return _jsonResponse(_cropCycle());
    });

    await _pumpHistory(tester, fixture);
    await tester.pumpAndSettle();

    expect(find.text('Current correction #99'), findsOneWidget);
    expect(find.text('Latest outside page'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('correction-card-31')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('correction-card-31')), findsOneWidget);
  });

  testWidgets(
    'archived Crop Cycle remains readable and correction is disabled',
    (tester) async {
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/corrections')) {
          return _jsonResponse(_history());
        }
        return _jsonResponse(_cropCycle(archived: true));
      });

      await _pumpHistory(tester, fixture);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('correction-history-archived')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('create-correction-button')), findsNothing);
      expect(find.byKey(const Key('correction-original-card')), findsOneWidget);
    },
  );

  testWidgets('form sends one UUID and exact five-field payload', (
    tester,
  ) async {
    var uuidCalls = 0;
    var postCalls = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      if (request.method == 'POST') {
        postCalls += 1;
        expect(request.headers['idempotency-key'], _uuid);
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        expect(payload, {
          'supersedes_correction_id': null,
          'observation_date': '2027-01-02',
          'category': 'general',
          'notes': 'සිංහල தமிழ் 🌱  internal  spacing',
          'reason': 'Corrected because  spacing matters 🌾',
        });
        expect(payload.length, 5);
        return _jsonResponse(
          _correction(
            31,
            date: '2027-01-02',
            notes: 'සිංහල தமிழ் 🌱  internal  spacing',
            reason: 'Corrected because  spacing matters 🌾',
          ),
          status: 201,
        );
      }
      fail('Unexpected ${request.method} ${request.url}');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AddCropObservationCorrectionScreen(
          cropCycleId: 7,
          observationId: 18,
          cropLabel: 'Rice (Crop Cycle #7)',
          history: _historyModel(),
          correctionService: fixture.corrections,
          archiveService: fixture.archive,
          session: fixture.session,
          uuidGenerator: () {
            uuidCalls += 1;
            return _uuid;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('correction-date-field')),
      '2027-01-02',
    );
    await tester.enterText(
      find.byKey(const Key('correction-notes-field')),
      '  සිංහල தமிழ் 🌱  internal  spacing  ',
    );
    await tester.enterText(
      find.byKey(const Key('correction-reason-field')),
      '  Corrected because  spacing matters 🌾  ',
    );
    await tester.drag(
      find.byKey(const Key('correction-form')),
      const Offset(0, -1100),
    );
    await tester.pumpAndSettle();
    tester
        .widget<FilledButton>(
          find.byKey(const Key('save-correction-button')),
        )
        .onPressed!();
    await tester.pumpAndSettle();

    expect(uuidCalls, 1);
    expect(postCalls, 1);
  });

  testWidgets('reason enforces the 2,000 Unicode code-point boundary', (
    tester,
  ) async {
    var posts = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      posts += 1;
      return _jsonResponse(_correction(31), status: 201);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AddCropObservationCorrectionScreen(
          cropCycleId: 7,
          observationId: 18,
          cropLabel: 'Rice',
          history: _historyModel(),
          correctionService: fixture.corrections,
          archiveService: fixture.archive,
          session: fixture.session,
          uuidGenerator: () => _uuid,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('correction-reason-field')),
      '${List.filled(2000, '🌱').join()}x',
    );
    await tester.drag(
      find.byKey(const Key('correction-form')),
      const Offset(0, -1100),
    );
    await tester.pumpAndSettle();
    tester
        .widget<FilledButton>(
          find.byKey(const Key('save-correction-button')),
        )
        .onPressed!();
    await tester.pump();

    expect(
      find.text('Reason must be 2,000 Unicode characters or fewer.'),
      findsOneWidget,
    );
    expect(posts, 0);
  });
}

Future<void> _pumpHistory(WidgetTester tester, _Fixture fixture) async {
  await tester.pumpWidget(
    MaterialApp(
      home: CropObservationCorrectionHistoryScreen(
        cropCycleId: 7,
        observationId: 18,
        cropLabel: 'Rice (Crop Cycle #7)',
        correctionService: fixture.corrections,
        archiveService: fixture.archive,
        session: fixture.session,
      ),
    ),
  );
}

Future<_Fixture> _fixture(MockClientHandler handler) async {
  final now = DateTime.utc(2026, 12, 6, 12);
  final client = ApiClient(
    client: MockClient(handler),
    timeout: const Duration(seconds: 1),
  );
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
      expiresIn: const Duration(minutes: 30),
      refreshExpiresIn: const Duration(days: 7),
    ),
    UserProfile(
      id: 7,
      name: 'Farmer 7',
      email: 'farmer7@example.com',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: now,
    ),
  );
  return _Fixture(
    corrections: CropObservationCorrectionService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
    archive: CropCycleArchiveService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
    session: session,
  );
}

CropObservationCorrectionHistory _historyModel() =>
    CropObservationCorrectionHistory.fromJson(
      _history(),
      expectedCropCycleId: 7,
      expectedObservationId: 18,
      expectedLimit: 20,
      expectedOffset: 0,
    );

Map<String, dynamic> _history({
  List<Object?> corrections = const [],
  Map<String, dynamic>? latest,
}) => {
  'original': _original(),
  'corrections': corrections,
  'latest': latest ?? _latestOriginal(),
  'limit': 20,
  'offset': 0,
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

Map<String, dynamic> _latestCorrection(int id, {String? notes}) => {
  'source': 'correction',
  'observation_id': 18,
  'correction_id': id,
  'crop_cycle_id': 7,
  'observation_date': '2026-11-30',
  'category': 'growth',
  'notes': notes ?? 'Corrected note',
  'created_at': '2026-11-30T11:00:00Z',
};

Map<String, dynamic> _correction(
  int id, {
  String date = '2026-11-30',
  String notes = 'Corrected note',
  String reason = 'Wrong date',
}) => {
  'id': id,
  'observation_id': 18,
  'supersedes_correction_id': null,
  'observation_date': date,
  'category': 'general',
  'notes': notes,
  'reason': reason,
  'created_at': '2026-11-30T11:00:00Z',
};

Map<String, dynamic> _cropCycle({bool archived = false}) => {
  'id': 7,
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
  'version': 1,
  'archived_at': archived ? '2026-12-02T10:30:00Z' : null,
};

http.Response _jsonResponse(Object body, {int status = 200}) =>
    http.Response(jsonEncode(body), status);

class _Fixture {
  const _Fixture({
    required this.corrections,
    required this.archive,
    required this.session,
  });
  final CropObservationCorrectionService corrections;
  final CropCycleArchiveService archive;
  final AuthSession session;
}
