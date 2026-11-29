import 'dart:async';

import 'package:agrocrew/features/crops/data/crop_cycle_service.dart';
import 'package:agrocrew/features/crops/presentation/crop_cycle_details_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observation_details_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observations_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'observation_ui_test_support.dart';

void main() {
  testWidgets('authoritative GET displays complete notes and UTC metadata', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((request) async {
      calls += 1;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/crops/12/observations/41');
      expect(request.headers['authorization'], 'Bearer access-ui');
      return jsonHttpResponse(
        observationJson(
          41,
          category: 'pest_or_disease_symptom',
          notes: 'Complete தமிழ் සිංහල notes\nwith a second line 🌱',
        ),
      );
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Pest or Disease Symptoms'), findsOneWidget);
    expect(find.textContaining('Complete தமிழ் සිංහල'), findsOneWidget);
    expect(find.text('41'), findsOneWidget);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
    expect(find.text('2026-11-28 10:11:12'), findsOneWidget);
    expect(find.text('2026-11-28 12:13:14'), findsOneWidget);
    expect(find.text('Created (UTC)'), findsOneWidget);
    expect(find.text('Last updated (UTC)'), findsOneWidget);
  });

  testWidgets('refresh issues another GET and replaces details', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      return jsonHttpResponse(
        observationJson(41, notes: calls == 1 ? 'Initial' : 'Refreshed'),
      );
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('observation-details-refresh')));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Refreshed'), findsOneWidget);
    expect(find.text('Initial'), findsNothing);
  });

  testWidgets('404 unavailable returns to same timeline', (tester) async {
    var detailCalls = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.url.path.endsWith('/41')) {
        detailCalls += 1;
        return http.Response('{"detail":"private"}', 404);
      }
      return jsonHttpResponse([observationJson(41)]);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CropObservationsScreen(
          cropCycleId: 12,
          cropLabel: 'Tomato',
          observationService: fixture.service,
          session: fixture.session,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('observation-41')));
    await tester.pumpAndSettle();
    expect(detailCalls, 1);
    expect(find.text('This observation is unavailable.'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(find.byKey(const Key('return-to-observations-button')));
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('observation-41')), findsOneWidget);
  });

  testWidgets('network Retry recovers without PUT or DELETE', (tester) async {
    var gets = 0;
    var mutations = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.method != 'GET') mutations += 1;
      gets += 1;
      if (gets == 1) throw http.ClientException('private');
      return jsonHttpResponse(observationJson(41, notes: 'Recovered'));
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    expect(find.textContaining('Check your connection'), findsOneWidget);
    await tester.tap(find.byKey(const Key('observation-details-retry')));
    await tester.pumpAndSettle();
    expect(find.text('Recovered'), findsOneWidget);
    expect(gets, 2);
    expect(mutations, 0);
  });

  testWidgets('logout during delayed GET closes protected details', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((request) async {
      if (request.url.path.endsWith('/logout')) return http.Response('', 204);
      return pending.future;
    });
    await tester.pumpWidget(MaterialApp(home: _DetailsHost(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await fixture.session.logout(fixture.authService);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationDetailsScreen), findsNothing);
    pending.complete(
      jsonHttpResponse(observationJson(41, notes: 'Old account')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old account'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account replacement rejects delayed detail response', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await tester.pumpWidget(MaterialApp(home: _DetailsHost(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await replaceObservationUiAccount(fixture);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationDetailsScreen), findsNothing);
    pending.complete(
      jsonHttpResponse(observationJson(41, notes: 'Old account detail')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old account detail'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CropCycle Details opens observations with correct parent ID', (
    tester,
  ) async {
    final paths = <String>[];
    final fixture = await observationUiFixture((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/api/v1/crops/12') {
        return jsonHttpResponse({
          'id': 12,
          'farm_id': 4,
          'crop_type': 'Tomato',
          'variety': null,
          'planting_date': '2026-11-01',
          'expected_harvest_date': null,
          'status': 'active',
          'plant_count': null,
          'notes': null,
          'created_at': '2026-11-01T10:00:00Z',
          'updated_at': '2026-11-01T10:00:00Z',
        });
      }
      expect(request.url.path, '/api/v1/crops/12/observations');
      expect(request.url.queryParameters, {'limit': '20', 'offset': '0'});
      return jsonHttpResponse([]);
    });
    final crops = CropCycleService(
      apiClient: fixture.service.apiClient,
      session: fixture.session,
      authService: fixture.authService,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CropCycleDetailsScreen(
          cropCycleService: crops,
          cropObservationService: fixture.service,
          session: fixture.session,
          cropCycleId: 12,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('crop-observations-button'));
    await tester.scrollUntilVisible(
      button,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsOneWidget);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
    expect(paths, ['/api/v1/crops/12', '/api/v1/crops/12/observations']);
  });

  for (final config in [
    (const Size(320, 700), 1.0),
    (const Size(1500, 1000), 1.8),
  ]) {
    testWidgets('details fit ${config.$1} scale ${config.$2}', (tester) async {
      final fixture = await observationUiFixture(
        (_) async => jsonHttpResponse(
          observationJson(41, notes: ('தமிழ் සිංහල English 🌱\n' * 30).trim()),
        ),
      );
      await _pump(tester, fixture, size: config.$1, textScale: config.$2);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('observation-details-content')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _pump(
  WidgetTester tester,
  ObservationUiFixture fixture, {
  Size size = const Size(900, 1400),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: CropObservationDetailsScreen(
        cropCycleId: 12,
        observationId: 41,
        cropLabel: 'Tomato (Crop Cycle #12)',
        observationService: fixture.service,
        session: fixture.session,
      ),
    ),
  );
}

class _DetailsHost extends StatelessWidget {
  const _DetailsHost({required this.fixture});
  final ObservationUiFixture fixture;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CropObservationDetailsScreen(
            cropCycleId: 12,
            observationId: 41,
            cropLabel: 'Tomato (Crop Cycle #12)',
            observationService: fixture.service,
            session: fixture.session,
          ),
        ),
      ),
      child: const Text('Open'),
    ),
  );
}
