import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/auth/presentation/authenticated_profile_screen.dart';
import 'package:agrocrew/features/crops/data/crop_cycle_service.dart';
import 'package:agrocrew/features/crops/data/crop_observation_service.dart';
import 'package:agrocrew/features/crops/presentation/crop_cycle_details_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observation_details_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observations_screen.dart';
import 'package:agrocrew/features/farms/data/farm_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('authenticated create list detail journey uses production flow', (
    tester,
  ) async {
    const submittedObservationDate = '2026-11-30';
    final observations = <Map<String, Object?>>[];
    final requests = <http.Request>[];
    var posts = 0;
    var detailGets = 0;
    final fixture = await _fixture((request) async {
      requests.add(request);
      final path = request.url.path;
      if (path == '/api/v1/farms') return _json([_farm(4, 'North Farm')]);
      if (path == '/api/v1/crops' && request.method == 'GET') {
        return _json([_crop(31)]);
      }
      if (path == '/api/v1/crops/31' && request.method == 'GET') {
        return _json(_crop(31));
      }
      if (path == '/api/v1/crops/31/observations' && request.method == 'GET') {
        return _json(observations);
      }
      if (path == '/api/v1/crops/31/observations' && request.method == 'POST') {
        posts += 1;
        final body = _body(request);
        expect(body.keys.toSet(), {'observation_date', 'category', 'notes'});
        expect(body, {
          'observation_date': submittedObservationDate,
          'category': 'growth',
          'notes': 'New leaves\nதமிழ் සිංහල 🌱',
        });
        final created = _observation(
          71,
          observationDate: submittedObservationDate,
          category: 'growth',
          notes: 'New leaves\nதமிழ் සිංහල 🌱',
        );
        expect(created['observation_date'], body['observation_date']);
        observations.insert(0, created);
        return _json(created, status: 201);
      }
      if (path == '/api/v1/crops/31/observations/71' &&
          request.method == 'GET') {
        detailGets += 1;
        return _json({
          ...observations.single,
          'notes': 'New leaves\nதமிழ் සිංහල 🌱\nAuthoritative full note',
        });
      }
      return http.Response('{}', 404);
    });
    addTearDown(fixture.close);
    await _pumpProfile(tester, fixture);

    expect(find.byKey(const Key('authenticated-profile')), findsOneWidget);
    await tester.tap(find.byKey(const Key('my-crop-cycles-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('crop-cycle-card-31')), findsOneWidget);
    await tester.tap(find.byKey(const Key('open-crop-cycle-31')));
    await tester.pumpAndSettle();
    expect(find.text('Crop Cycle Details'), findsOneWidget);

    await _tapVisible(tester, const Key('crop-observations-button'));
    await tester.pumpAndSettle();
    final firstObservationList = requests.lastWhere(
      (request) =>
          request.method == 'GET' &&
          request.url.path == '/api/v1/crops/31/observations',
    );
    expect(firstObservationList.url.queryParameters, {
      'limit': '20',
      'offset': '0',
    });
    expect(
      find.text('No observations recorded yet.'),
      findsOneWidget,
      reason:
          'requests=${requests.map((request) => '${request.method} ${request.url}').toList()}; '
          'texts=${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).toList()}',
    );
    await tester.tap(find.byKey(const Key('empty-add-observation-button')));
    await tester.pumpAndSettle();
    expect(find.text('Tomato (Crop Cycle #31)'), findsOneWidget);
    await _enter(
      tester,
      const Key('observation-date-field'),
      submittedObservationDate,
    );
    await _select(tester, const Key('observation-category-field'), 'Growth');
    await _enter(
      tester,
      const Key('observation-notes-field'),
      '  New leaves\nதமிழ் සිංහල 🌱  ',
    );
    await _tapVisible(tester, const Key('save-observation-button'));
    await tester.pumpAndSettle();

    expect(posts, 1);
    expect(observations.single['observation_date'], submittedObservationDate);
    expect(find.byKey(const ValueKey('observation-71')), findsOneWidget);
    expect(find.text(submittedObservationDate), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('observation-71')));
    await tester.pumpAndSettle();
    expect(detailGets, 1);
    expect(find.text('Growth'), findsOneWidget);
    expect(find.text(submittedObservationDate), findsOneWidget);
    expect(find.textContaining('Authoritative full note'), findsOneWidget);
    expect(find.text('Observation ID'), findsOneWidget);
    expect(find.text('Edit Observation'), findsNothing);
    expect(find.text('Delete Observation'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(CropCycleDetailsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('crop-cycle-card-31')), findsOneWidget);
    expect(
      requests
          .where((request) => request.url.path.contains('/observations'))
          .every(
            (request) =>
                request.headers['authorization'] == 'Bearer integration-access',
          ),
      isTrue,
    );
    _marker('JOURNEY_PASS');
  });

  testWidgets('pagination deduplication and recoverable refresh stay stable', (
    tester,
  ) async {
    final offsets = <String>[];
    var offset20Calls = 0;
    var zeroCalls = 0;
    final loadMoreFailure = Completer<http.Response>();
    final loadMoreSuccess = Completer<http.Response>();
    final refreshFailure = Completer<http.Response>();
    final refreshSuccess = Completer<http.Response>();
    final fixture = await _fixture((request) async {
      final offset = request.url.queryParameters['offset']!;
      offsets.add(offset);
      if (offset == '0') {
        zeroCalls += 1;
        if (zeroCalls == 2) return refreshFailure.future;
        if (zeroCalls >= 3) return refreshSuccess.future;
        return _json([for (var id = 40; id >= 21; id--) _observation(id)]);
      }
      if (offset == '20') {
        offset20Calls += 1;
        return offset20Calls == 1
            ? loadMoreFailure.future
            : loadMoreSuccess.future;
      }
      expect(offset, '40');
      return _json([_observation(1)]);
    });
    addTearDown(fixture.close);
    await _pumpTimeline(tester, fixture, size: const Size(900, 3000));
    await tester.pumpAndSettle();

    final loadMore = find.byKey(const Key('observations-load-more'));
    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await tester.pump();
    await _completeHttp(tester, loadMoreFailure, http.Response('{}', 500));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to load observations'), findsOneWidget);
    expect(find.byKey(const ValueKey('observation-21')), findsOneWidget);
    await tester.tap(find.text('Retry').last);
    await tester.pump();
    await _completeHttp(
      tester,
      loadMoreSuccess,
      _json([
        _observation(21),
        for (var id = 20; id >= 2; id--) _observation(id),
      ]),
    );
    expect(find.byKey(const ValueKey('observation-21')), findsOneWidget);
    expect(offsets.where((value) => value == '20').length, 2);

    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await _pumpUntilAbsent(tester, loadMore);
    expect(offsets, containsAllInOrder(['0', '20', '20', '40']));
    expect(find.byKey(const Key('observations-load-more')), findsNothing);

    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pump();
    await _completeHttp(tester, refreshFailure, http.Response('{}', 500));
    await tester.fling(
      find.byKey(const Key('observations-content')),
      const Offset(0, 6000),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to load observations'), findsOneWidget);
    expect(find.byKey(const ValueKey('observation-40')), findsOneWidget);
    await tester.tap(find.text('Retry').first);
    await tester.pump();
    await _completeHttp(
      tester,
      refreshSuccess,
      _json([_observation(50, notes: 'Refreshed current')]),
    );
    expect(find.text('Refreshed current'), findsOneWidget);
    expect(offsets.last, '0');
    _marker('PAGINATION_PASS');
  });

  testWidgets('category labels and read-only authoritative details integrate', (
    tester,
  ) async {
    var detailGets = 0;
    var mutations = 0;
    final categories = [
      'general',
      'growth',
      'irrigation',
      'pest_or_disease_symptom',
      'soil',
      'other',
    ];
    final fixture = await _fixture((request) async {
      if (request.method == 'PUT' || request.method == 'DELETE') mutations += 1;
      if (request.url.path.endsWith('/observations/105')) {
        detailGets += 1;
        return _json(
          _observation(
            105,
            category: 'pest_or_disease_symptom',
            notes: 'Authoritative தமிழ் සිංහල symptom 🌿',
          ),
        );
      }
      return _json([
        for (var index = 0; index < categories.length; index++)
          _observation(
            108 - index,
            category: categories[index],
            notes: index == 3 ? 'Cached symptom preview' : 'Note $index',
          ),
      ]);
    });
    addTearDown(fixture.close);
    await _pumpTimeline(tester, fixture);
    await tester.pumpAndSettle();

    for (final label in [
      'General',
      'Growth',
      'Irrigation',
      'Pest or Disease Symptoms',
      'Soil',
      'Other',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('observation-105')));
    await tester.pumpAndSettle();
    expect(detailGets, 1);
    expect(find.textContaining('Authoritative தமிழ் සිංහල'), findsOneWidget);
    expect(find.textContaining('Cached symptom preview'), findsNothing);
    expect(find.text('2026-11-27'), findsOneWidget);
    expect(find.text('Edit Observation'), findsNothing);
    expect(find.text('Delete Observation'), findsNothing);
    expect(mutations, 0);
    _marker('READ_ONLY_DETAILS_PASS');
  });

  testWidgets('ambiguous POST requires fresh inspection after older GET', (
    tester,
  ) async {
    final olderGet = Completer<http.Response>();
    final freshInspection = Completer<http.Response>();
    var gets = 0;
    var posts = 0;
    final fixture = await _fixture((request) {
      if (request.method == 'POST') {
        posts += 1;
        return Future.value(http.Response('{}', 500));
      }
      gets += 1;
      return switch (gets) {
        1 => Future.value(_json([_observation(1, notes: 'Initial')])),
        2 => olderGet.future,
        3 => freshInspection.future,
        _ => Future.value(
          _json([_observation(4, notes: 'Authoritative inspection')]),
        ),
      };
    }, timeout: const Duration(days: 1));
    addTearDown(fixture.close);
    await _pumpTimeline(tester, fixture);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pump();
    await _submitObservation(tester);
    expect(posts, 1);
    expect(find.textContaining('may have been saved'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const Key('cancel-add-observation-bottom-button')),
          )
          .onPressed,
      isNull,
    );
    tester
        .widget<FilledButton>(
          find.byKey(const Key('inspect-observations-button')),
        )
        .onPressed!();
    await tester.pump();
    olderGet.complete(_json([_observation(2, notes: 'Older data')]));
    await tester.pump();
    await tester.pump();
    expect(gets, 3);
    expect(
      tester
          .widget<FloatingActionButton>(
            find.byKey(const Key('add-observation-button')),
          )
          .onPressed,
      isNull,
    );
    freshInspection.complete(http.Response('{}', 500));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('authoritative refresh is required'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('retry-observation-inspection')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('retry-observation-inspection')));
    await tester.pumpAndSettle();
    expect(find.text('Authoritative inspection'), findsOneWidget);
    expect(
      tester
          .widget<FloatingActionButton>(
            find.byKey(const Key('add-observation-button')),
          )
          .onPressed,
      isNotNull,
    );
    expect(posts, 1);
    _marker('AMBIGUITY_RACE_PASS');
  });

  testWidgets('logout and account replacement reject delayed protected data', (
    tester,
  ) async {
    final timelinePending = Completer<http.Response>();
    final timelineFixture = await _fixture((request) async {
      if (request.url.path.endsWith('/logout')) return http.Response('', 204);
      return timelinePending.future;
    });
    addTearDown(timelineFixture.close);
    await tester.pumpWidget(
      MaterialApp(home: _TimelineHost(fixture: timelineFixture)),
    );
    await tester.tap(find.text('Open Timeline'));
    await tester.pump();
    await timelineFixture.session.logout(timelineFixture.auth);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsNothing);
    timelinePending.complete(
      _json([_observation(90, notes: 'Logged-out account data')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Logged-out account data'), findsNothing);

    final detailPending = Completer<http.Response>();
    final detailFixture = await _fixture((_) => detailPending.future);
    addTearDown(detailFixture.close);
    await tester.pumpWidget(
      MaterialApp(home: _DetailsHost(fixture: detailFixture)),
    );
    await tester.tap(find.text('Open Details'));
    await tester.pump();
    await _replaceAccount(detailFixture);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationDetailsScreen), findsNothing);
    detailPending.complete(
      _json(_observation(71, notes: 'Previous-account detail')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Previous-account detail'), findsNothing);
    expect(tester.takeException(), isNull);
    _marker('SESSION_ISOLATION_PASS');
  });

  testWidgets('CropCycle delete conflict remains definite after observations', (
    tester,
  ) async {
    var deletes = 0;
    final fixture = await _fixture((request) async {
      final path = request.url.path;
      if (path == '/api/v1/crops/31' && request.method == 'GET') {
        return _json(_crop(31));
      }
      if (path == '/api/v1/crops/31' && request.method == 'DELETE') {
        deletes += 1;
        return http.Response('{"detail":"private constraint"}', 409);
      }
      if (path == '/api/v1/crops/31/observations') {
        return _json([_observation(71)]);
      }
      return http.Response('{}', 404);
    });
    addTearDown(fixture.close);
    await _pumpCropDetails(tester, fixture);
    await tester.pumpAndSettle();
    await _tapVisible(tester, const Key('crop-observations-button'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-71')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tapVisible(tester, const Key('delete-crop-cycle-button'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delete-crop-cycle-confirm')));
    await tester.pumpAndSettle();
    expect(deletes, 1);
    expect(
      find.text(
        'This crop cycle cannot be deleted because it has related records.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('private constraint'), findsNothing);
    expect(find.byType(CropCycleDetailsScreen), findsOneWidget);
    expect(find.text('Force Delete'), findsNothing);
    _marker('DELETE_CONFLICT_PASS');
  });
}

void _marker(String value) {
  debugPrint('STEP28E_OBSERVATION_${kIsWeb ? 'WEB' : 'NATIVE'}_$value');
}

Future<void> _pumpProfile(WidgetTester tester, _Fixture fixture) async {
  _configureView(tester);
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

Future<void> _completeHttp(
  WidgetTester tester,
  Completer<http.Response> completer,
  http.Response response,
) async {
  completer.complete(response);
  await tester.runAsync(() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pumpAndSettle();
}

Future<void> _pumpUntilAbsent(WidgetTester tester, Finder finder) async {
  for (var turn = 0; turn < 50 && finder.evaluate().isNotEmpty; turn++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _pumpTimeline(
  WidgetTester tester,
  _Fixture fixture, {
  Size size = const Size(900, 1400),
}) async {
  _configureView(tester, size: size);
  await tester.pumpWidget(
    MaterialApp(
      home: CropObservationsScreen(
        cropCycleId: 31,
        cropLabel: 'Tomato',
        observationService: fixture.observations,
        session: fixture.session,
      ),
    ),
  );
}

Future<void> _pumpCropDetails(WidgetTester tester, _Fixture fixture) async {
  _configureView(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: CropCycleDetailsScreen(
        cropCycleService: fixture.crops,
        cropObservationService: fixture.observations,
        session: fixture.session,
        cropCycleId: 31,
        knownFarmId: 4,
        knownFarmName: 'North Farm',
      ),
    ),
  );
}

void _configureView(WidgetTester tester, {Size size = const Size(900, 1400)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _submitObservation(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('add-observation-button')));
  await tester.pumpAndSettle();
  await _enter(tester, const Key('observation-date-field'), '2026-11-30');
  await _select(tester, const Key('observation-category-field'), 'General');
  await _enter(tester, const Key('observation-notes-field'), 'Field note');
  await _tapVisible(tester, const Key('save-observation-button'));
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, Key key, String label) async {
  final field = find.byKey(key);
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, Key key, String value) async {
  final field = find.byKey(key);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump();
}

Future<void> _tapVisible(WidgetTester tester, Key key) async {
  final target = find.byKey(key);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      400,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 30,
    );
  }
  await tester.ensureVisible(target);
  await tester.tap(target);
}

Future<_Fixture> _fixture(
  MockClientHandler handler, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final now = DateTime.utc(2026, 11, 30, 12);
  final client = ApiClient(client: MockClient(handler), timeout: timeout);
  final auth = AuthService(client, clock: () => now);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => now,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'integration-access',
      refreshToken: 'integration-refresh',
      issuedAt: now,
      expiresIn: const Duration(minutes: 30),
      refreshExpiresIn: const Duration(days: 7),
    ),
    UserProfile(
      id: 17,
      name: 'Synthetic Integration Farmer',
      email: 'observation-integration@example.test',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: DateTime.utc(2026, 1, 1),
    ),
  );
  return _Fixture(
    client: client,
    auth: auth,
    session: session,
    farms: FarmService(apiClient: client, session: session, authService: auth),
    crops: CropCycleService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
    observations: CropObservationService(
      apiClient: client,
      session: session,
      authService: auth,
    ),
  );
}

Future<void> _replaceAccount(_Fixture fixture) async {
  final now = DateTime.utc(2026, 11, 30, 13);
  await fixture.session.establishVerified(
    LoginResponse(
      accessToken: 'replacement-access',
      refreshToken: 'replacement-refresh',
      issuedAt: now,
      expiresIn: const Duration(minutes: 30),
      refreshExpiresIn: const Duration(days: 7),
    ),
    UserProfile(
      id: 18,
      name: 'Replacement Integration Farmer',
      email: 'replacement-observation@example.test',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: DateTime.utc(2026, 1, 1),
    ),
  );
}

Map<String, Object?> _body(http.Request request) =>
    (jsonDecode(request.body) as Map<String, dynamic>).cast<String, Object?>();

Map<String, Object?> _farm(int id, String name) => {
  'id': id,
  'user_id': 17,
  'name': name,
  'latitude': null,
  'longitude': null,
  'area_value': null,
  'area_unit': null,
  'notes': null,
  'created_at': '2026-10-01T10:00:00Z',
  'updated_at': '2026-10-01T10:00:00Z',
};

Map<String, Object?> _crop(int id) => {
  'id': id,
  'farm_id': 4,
  'crop_type': 'Tomato',
  'variety': 'Roma',
  'planting_date': '2026-11-01',
  'expected_harvest_date': '2027-02-01',
  'status': 'active',
  'plant_count': 30,
  'notes': 'Synthetic CropCycle',
  'archived_at': null,
  'version': 1,
  'created_at': '2026-11-01T10:00:00Z',
  'updated_at': '2026-11-01T10:00:00Z',
};

Map<String, Object?> _observation(
  int id, {
  String observationDate = '2026-11-27',
  String category = 'general',
  String notes = 'Synthetic observation',
}) => {
  'id': id,
  'crop_cycle_id': 31,
  'observation_date': observationDate,
  'category': category,
  'notes': notes,
  'created_at': '2026-11-28T10:11:12Z',
  'updated_at': '2026-11-28T12:13:14Z',
};

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

class _Fixture {
  const _Fixture({
    required this.client,
    required this.auth,
    required this.session,
    required this.farms,
    required this.crops,
    required this.observations,
  });

  final ApiClient client;
  final AuthService auth;
  final AuthSession session;
  final FarmService farms;
  final CropCycleService crops;
  final CropObservationService observations;

  void close() {
    session.dispose();
    client.close();
  }
}

class _TimelineHost extends StatelessWidget {
  const _TimelineHost({required this.fixture});

  final _Fixture fixture;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CropObservationsScreen(
            cropCycleId: 31,
            observationService: fixture.observations,
            session: fixture.session,
          ),
        ),
      ),
      child: const Text('Open Timeline'),
    ),
  );
}

class _DetailsHost extends StatelessWidget {
  const _DetailsHost({required this.fixture});

  final _Fixture fixture;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CropObservationDetailsScreen(
            cropCycleId: 31,
            observationId: 71,
            cropLabel: 'Tomato (Crop Cycle #31)',
            observationService: fixture.observations,
            session: fixture.session,
          ),
        ),
      ),
      child: const Text('Open Details'),
    ),
  );
}
