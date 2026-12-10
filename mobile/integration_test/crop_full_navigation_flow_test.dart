import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/auth/presentation/authenticated_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'production UI navigates correction chain through archive and restore',
    (tester) async {
      final backend = _LifecycleBackend();
      final fixture = await _fixture(backend.handle);
      addTearDown(fixture.close);
      await _pumpProfile(tester, fixture);

      await tester.tap(find.byKey(const Key('my-crop-cycles-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('crop-cycle-card-31')),
        findsOneWidget,
        reason:
            'requests=${backend.requests}; texts=${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).toList()}',
      );
      await tester.tap(find.byKey(const Key('open-crop-cycle-31')));
      await tester.pumpAndSettle();
      await _tapVisible(tester, const Key('crop-observations-button'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('observation-timeline-original-preview-notice')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('observation-71')), findsOneWidget);
      expect(find.byKey(const ValueKey('observation-72')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('observation-71')));
      await tester.pumpAndSettle();
      expect(find.text('Original immutable observation'), findsWidgets);
      await _tapVisible(tester, const Key('open-correction-history-button'));
      await tester.pumpAndSettle();

      await _createCorrection(
        tester,
        date: '2026-11-29',
        category: 'Growth',
        notes: 'Corrected A தமிழ் සිංහල',
        reason: 'Farmer verified correction A',
      );
      expect(find.byKey(const ValueKey('correction-card-801')), findsOneWidget);
      expect(find.text('Corrected A தமிழ் සිංහල'), findsWidgets);

      await _createCorrection(
        tester,
        date: '2026-11-30',
        category: 'Soil',
        notes: 'Authoritative correction B',
        reason: 'Farmer verified correction B',
      );
      expect(find.byKey(const ValueKey('correction-card-801')), findsOneWidget);
      expect(find.byKey(const ValueKey('correction-card-802')), findsOneWidget);
      expect(find.text('Authoritative correction B'), findsWidgets);
      expect(find.byKey(const Key('correction-original-card')), findsOneWidget);
      expect(backend.original['notes'], 'Original immutable observation');
      expect(backend.corrections.map((row) => row['id']), [801, 802]);
      expect(backend.corrections[0]['supersedes_correction_id'], isNull);
      expect(backend.corrections[1]['supersedes_correction_id'], 801);
      expect(backend.correctionPosts, 2);
      expect(backend.idempotencyKeys.toSet().length, 2);
      expect(backend.idempotencyKeys, everyElement(matches(_uuidPattern)));

      backend.injectConcurrentCorrection = true;
      await _fillAndSubmitCorrection(
        tester,
        date: '2026-12-01',
        category: 'Other',
        notes: 'Stale correction must be rejected',
        reason: 'Conflict exercise',
      );
      expect(find.byKey(const Key('correction-submit-error')), findsOneWidget);
      expect(
        find.byKey(const Key('refresh-conflicted-history-button')),
        findsOneWidget,
      );
      expect(backend.correctionPosts, 3);
      await tester.tap(
        find.byKey(const Key('refresh-conflicted-history-button')),
      );
      await tester.pumpAndSettle();
      await _scrollHistoryTo(tester, const ValueKey('correction-card-803'));
      expect(find.byKey(const ValueKey('correction-card-803')), findsOneWidget);
      expect(find.text('Concurrent authoritative correction'), findsWidgets);

      backend.ambiguousCommitNext = true;
      await _fillAndSubmitCorrection(
        tester,
        date: '2026-12-02',
        category: 'Irrigation',
        notes: 'Ambiguous committed correction',
        reason: 'Inspect after uncertain response',
      );
      expect(find.byKey(const Key('correction-submit-error')), findsOneWidget);
      expect(
        find.byKey(const Key('inspect-correction-history-button')),
        findsOneWidget,
      );
      expect(backend.correctionPosts, 4);
      await tester.tap(
        find.byKey(const Key('inspect-correction-history-button')),
      );
      await tester.pumpAndSettle();
      await _scrollHistoryTo(tester, const ValueKey('correction-card-804'));
      expect(find.byKey(const ValueKey('correction-card-804')), findsOneWidget);
      expect(find.text('Ambiguous committed correction'), findsWidgets);
      expect(backend.postKeys.toSet().length, 4);
      expect(backend.postKeys, everyElement(matches(_uuidPattern)));

      await tester.tap(find.byKey(const Key('correction-history-back')));
      await tester.pumpAndSettle();
      expect(find.text('Ambiguous committed correction'), findsOneWidget);
      expect(find.text('Original immutable observation'), findsWidgets);
      await tester.tap(find.byKey(const Key('observation-details-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('observation-71')), findsOneWidget);
      expect(find.byKey(const ValueKey('observation-72')), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      backend.advanceVersionBeforeNextLifecycle = true;
      await _tapVisible(tester, const Key('archive-crop-cycle-button'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('archive-crop-cycle-confirm')));
      await tester.pumpAndSettle();
      expect(backend.lifecycleMutations, 1);
      expect(backend.archived, isFalse);
      expect(
        find.byKey(const Key('crop-cycle-mutation-error')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('inspect-after-delete-button')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('inspect-after-delete-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('archive-crop-cycle-button')),
        findsOneWidget,
      );
      await _tapVisible(tester, const Key('archive-crop-cycle-button'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('archive-crop-cycle-confirm')));
      await tester.pumpAndSettle();
      expect(backend.version, 5);
      expect(backend.archived, isTrue);
      expect(backend.status, 'active');
      expect(backend.archiveBodies, [
        {'expected_version': 3},
        {'expected_version': 4},
      ]);
      expect(
        find.byKey(const Key('archived-crop-cycle-read-only')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('edit-crop-cycle-button')), findsNothing);
      expect(find.byKey(const Key('delete-crop-cycle-button')), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Archived'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('archived-crop-cycle-31')), findsOneWidget);
      await tester.tap(find.byKey(const Key('open-crop-cycle-31')));
      await tester.pumpAndSettle();
      expect(find.text('Version'), findsOneWidget);
      expect(find.text('5'), findsWidgets);
      await _tapVisible(tester, const Key('crop-observations-button'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('add-observation-button')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('observation-71')));
      await tester.pumpAndSettle();
      await _tapVisible(tester, const Key('open-correction-history-button'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('correction-history-archived')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('create-correction-button')), findsNothing);
      expect(find.byKey(const ValueKey('correction-card-801')), findsOneWidget);
      expect(find.byKey(const ValueKey('correction-card-802')), findsOneWidget);
      await tester.tap(find.byKey(const Key('correction-history-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('observation-details-back')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await _tapVisible(tester, const Key('restore-crop-cycle-button'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('restore-crop-cycle-confirm')));
      await tester.pumpAndSettle();
      expect(backend.version, 6);
      expect(backend.archived, isFalse);
      expect(backend.restoreBodies.single, {'expected_version': 5});
      expect(backend.lifecycleMutations, 3);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Active'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('crop-cycle-card-31')), findsOneWidget);
      expect(backend.corrections.length, 4);
      expect(backend.correctionPosts, 4);
      expect(backend.authorizations, isNotEmpty);
      expect(
        backend.authorizations,
        everyElement('Bearer full-navigation-token'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('fixture permits identical committed replay after archive', () async {
    final backend = _LifecycleBackend();
    const key = '123e4567-e89b-42d3-a456-426614174000';
    const newKey = '123e4567-e89b-42d3-a456-426614174001';
    final payload = <String, Object?>{
      'supersedes_correction_id': null,
      'observation_date': '2026-11-29',
      'category': 'growth',
      'notes': 'Committed before archive',
      'reason': 'Fixture contract verification',
    };

    final created = await backend.handle(_correctionRequest(key, payload));
    expect(created.statusCode, 201);
    expect(backend.corrections, hasLength(1));

    final archived = await backend.handle(
      _fixtureRequest(
        'PUT',
        '/api/v1/crops/31/archive',
        body: {'expected_version': 3},
      ),
    );
    expect(archived.statusCode, 200);
    expect(backend.archived, isTrue);

    final replay = await backend.handle(_correctionRequest(key, payload));
    expect(replay.statusCode, 201);
    expect(jsonDecode(replay.body), jsonDecode(created.body));

    final changedPayload = Map<String, Object?>.from(payload)
      ..['notes'] = 'Changed payload must conflict';
    final changed = await backend.handle(
      _correctionRequest(key, changedPayload),
    );
    expect(changed.statusCode, 409);

    final newCorrection = await backend.handle(
      _correctionRequest(newKey, {
        ...payload,
        'supersedes_correction_id': 801,
        'notes': 'New archived correction must fail',
      }),
    );
    expect(newCorrection.statusCode, 409);
    expect(backend.corrections, hasLength(1));
    expect(backend.authorizations, everyElement('Bearer fixture-token'));
  });
}

Future<void> _createCorrection(
  WidgetTester tester, {
  required String date,
  required String category,
  required String notes,
  required String reason,
}) async {
  await _fillAndSubmitCorrection(
    tester,
    date: date,
    category: category,
    notes: notes,
    reason: reason,
  );
}

Future<void> _fillAndSubmitCorrection(
  WidgetTester tester, {
  required String date,
  required String category,
  required String notes,
  required String reason,
}) async {
  await _tapVisible(tester, const Key('create-correction-button'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('correction-date-field')), date);
  await tester.tap(find.byKey(const Key('correction-category-field')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(category).last);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('correction-notes-field')),
    notes,
  );
  await tester.enterText(
    find.byKey(const Key('correction-reason-field')),
    reason,
  );
  await _tapVisible(tester, const Key('save-correction-button'));
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      400,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 30,
    );
  }
  await tester.ensureVisible(finder);
  await tester.tap(finder);
}

Future<void> _scrollHistoryTo(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      300,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 20,
    );
  }
}

Future<void> _pumpProfile(WidgetTester tester, _Fixture fixture) async {
  tester.view.physicalSize = const Size(1000, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: AuthenticatedProfileScreen(
        authService: fixture.auth,
        session: fixture.session,
        featureApiClient: fixture.client,
      ),
    ),
  );
}

Future<_Fixture> _fixture(MockClientHandler handler) async {
  final now = DateTime.utc(2026, 12, 9, 12);
  final client = ApiClient(client: MockClient(handler));
  final auth = AuthService(client, clock: () => now);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => now,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'full-navigation-token',
      refreshToken: 'full-navigation-refresh',
      issuedAt: now,
      expiresIn: const Duration(minutes: 30),
      refreshExpiresIn: const Duration(days: 7),
    ),
    UserProfile(
      id: 29,
      name: 'Synthetic Navigation Farmer',
      email: 'full-navigation@example.test',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: DateTime.utc(2026, 1, 1),
    ),
  );
  return _Fixture(client: client, auth: auth, session: session);
}

class _LifecycleBackend {
  final requests = <String>[];
  final authorizations = <String?>[];
  final original = <String, Object?>{
    'id': 71,
    'crop_cycle_id': 31,
    'observation_date': '2026-11-28',
    'category': 'general',
    'notes': 'Original immutable observation',
    'created_at': '2026-11-28T10:00:00Z',
    'updated_at': '2026-11-28T10:00:00Z',
  };
  final corrections = <Map<String, Object?>>[];
  final idempotencyKeys = <String>[];
  final postKeys = <String>[];
  final committedByKey = <String, Map<String, Object?>>{};
  final payloadByKey = <String, String>{};
  final archiveBodies = <Map<String, Object?>>[];
  final restoreBodies = <Map<String, Object?>>[];
  var archived = false;
  var version = 3;
  var status = 'active';
  var correctionPosts = 0;
  var lifecycleMutations = 0;
  var injectConcurrentCorrection = false;
  var ambiguousCommitNext = false;
  var advanceVersionBeforeNextLifecycle = false;

  Future<http.Response> handle(http.Request request) async {
    requests.add('${request.method} ${request.url}');
    authorizations.add(
      request.headers['authorization'] ?? request.headers['Authorization'],
    );
    final path = request.url.path;
    if (path == '/api/v1/farms' && request.method == 'GET') {
      return _json([_farm]);
    }
    if (path == '/api/v1/crops' && request.method == 'GET') {
      final requestedArchived =
          request.url.queryParameters['archived'] == 'true';
      return _json(requestedArchived == archived ? [_crop] : []);
    }
    if (path == '/api/v1/crops/31' && request.method == 'GET') {
      return _json(_crop);
    }
    if (path == '/api/v1/crops/31/archive' &&
        (request.method == 'PUT' || request.method == 'DELETE')) {
      lifecycleMutations += 1;
      expect(request.headers['idempotency-key'], isNull);
      final body = _body(request);
      final restoring = request.method == 'DELETE';
      (restoring ? restoreBodies : archiveBodies).add(body);
      if (advanceVersionBeforeNextLifecycle) {
        advanceVersionBeforeNextLifecycle = false;
        version += 1;
      }
      if (body['expected_version'] != version) {
        return _json({'detail': 'stale version'}, status: 409);
      }
      final nextArchived = !restoring;
      if (nextArchived != archived) version += 1;
      archived = nextArchived;
      return _json(_crop);
    }
    if (path == '/api/v1/crops/31/observations' && request.method == 'GET') {
      return _json([original]);
    }
    if (path == '/api/v1/crops/31/observations/71' && request.method == 'GET') {
      return _json(original);
    }
    if (path == '/api/v1/crops/31/observations/71/corrections' &&
        request.method == 'GET') {
      return _json(_history(request));
    }
    if (path == '/api/v1/crops/31/observations/71/corrections' &&
        request.method == 'POST') {
      correctionPosts += 1;
      final key = request.headers['idempotency-key'];
      if (key == null || !RegExp(_uuidPattern).hasMatch(key)) {
        return _json({'detail': 'invalid idempotency key'}, status: 422);
      }
      postKeys.add(key);
      final body = _body(request);
      expect(body.keys.toSet(), {
        'supersedes_correction_id',
        'observation_date',
        'category',
        'notes',
        'reason',
      });
      final encoded = jsonEncode(body);
      final replay = committedByKey[key];
      if (replay != null) {
        return payloadByKey[key] == encoded
            ? _json(replay, status: 201)
            : _json({'detail': 'idempotency conflict'}, status: 409);
      }
      if (archived) return _json({'detail': 'archived'}, status: 409);
      if (injectConcurrentCorrection) {
        injectConcurrentCorrection = false;
        final predecessor = corrections.isEmpty ? null : corrections.last['id'];
        corrections.add({
          'id': 801 + corrections.length,
          'observation_id': 71,
          'supersedes_correction_id': predecessor,
          'observation_date': '2026-12-01',
          'category': 'other',
          'notes': 'Concurrent authoritative correction',
          'reason': 'Synthetic concurrent farmer update',
          'created_at': '2026-12-09T10:30:00Z',
        });
      }
      final tail = corrections.isEmpty ? null : corrections.last['id'];
      if (body['supersedes_correction_id'] != tail) {
        return _json({'detail': 'stale predecessor'}, status: 409);
      }
      idempotencyKeys.add(key);
      final row = <String, Object?>{
        'id': 801 + corrections.length,
        'observation_id': 71,
        ...body,
        'created_at': corrections.isEmpty
            ? '2026-12-09T12:00:00Z'
            : '2026-12-09T11:00:00Z',
      };
      corrections.add(row);
      committedByKey[key] = row;
      payloadByKey[key] = encoded;
      if (ambiguousCommitNext) {
        ambiguousCommitNext = false;
        return _json({'detail': 'uncertain after commit'}, status: 500);
      }
      return _json(row, status: 201);
    }
    return _json({'detail': 'not found'}, status: 404);
  }

  Map<String, Object?> _history(http.Request request) {
    final limit = int.parse(request.url.queryParameters['limit']!);
    final offset = int.parse(request.url.queryParameters['offset']!);
    final page = corrections.skip(offset).take(limit).toList();
    final tail = corrections.isEmpty ? null : corrections.last;
    return {
      'original': original,
      'corrections': page,
      'latest': tail == null
          ? {
              'source': 'original',
              'observation_id': 71,
              'correction_id': null,
              'crop_cycle_id': 31,
              'observation_date': original['observation_date'],
              'category': original['category'],
              'notes': original['notes'],
              'created_at': original['created_at'],
            }
          : {
              'source': 'correction',
              'observation_id': 71,
              'correction_id': tail['id'],
              'crop_cycle_id': 31,
              'observation_date': tail['observation_date'],
              'category': tail['category'],
              'notes': tail['notes'],
              'created_at': tail['created_at'],
            },
      'limit': limit,
      'offset': offset,
    };
  }

  Map<String, Object?> get _crop => {
    'id': 31,
    'farm_id': 4,
    'crop_type': 'Synthetic Pepper',
    'variety': 'Navigation',
    'planting_date': '2026-11-01',
    'expected_harvest_date': '2027-02-01',
    'status': status,
    'plant_count': 30,
    'notes': 'Synthetic full navigation fixture',
    'archived_at': archived ? '2026-12-09T12:30:00Z' : null,
    'version': version,
    'created_at': '2026-11-01T10:00:00Z',
    'updated_at': '2026-12-09T12:30:00Z',
  };

  static const _farm = <String, Object?>{
    'id': 4,
    'user_id': 29,
    'name': 'Synthetic Farm',
    'latitude': null,
    'longitude': null,
    'area_value': null,
    'area_unit': null,
    'notes': null,
    'created_at': '2026-10-01T10:00:00Z',
    'updated_at': '2026-10-01T10:00:00Z',
  };
}

Map<String, Object?> _body(http.Request request) =>
    (jsonDecode(request.body) as Map<String, dynamic>).cast<String, Object?>();

http.Request _fixtureRequest(
  String method,
  String path, {
  Map<String, Object?>? body,
}) => http.Request(method, Uri.parse('http://fixture.test$path'))
  ..headers['authorization'] = 'Bearer fixture-token'
  ..headers['content-type'] = 'application/json'
  ..body = jsonEncode(body ?? const <String, Object?>{});

http.Request _correctionRequest(
  String idempotencyKey,
  Map<String, Object?> body,
) => _fixtureRequest(
  'POST',
  '/api/v1/crops/31/observations/71/corrections',
  body: body,
)..headers['idempotency-key'] = idempotencyKey;

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

const _uuidPattern =
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$';

class _Fixture {
  const _Fixture({
    required this.client,
    required this.auth,
    required this.session,
  });
  final ApiClient client;
  final AuthService auth;
  final AuthSession session;

  void close() {
    session.dispose();
    client.close();
  }
}
