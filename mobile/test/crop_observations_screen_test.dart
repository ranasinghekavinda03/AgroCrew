import 'dart:async';

import 'package:agrocrew/features/crops/presentation/crop_observations_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'observation_ui_test_support.dart';

void main() {
  testWidgets('authenticated initial loading uses parent and first page', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    var calls = 0;
    final fixture = await observationUiFixture((request) {
      calls += 1;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/crops/12/observations');
      expect(request.url.queryParameters, {'limit': '20', 'offset': '0'});
      expect(request.headers['authorization'], 'Bearer access-ui');
      return response.future;
    });
    await _pump(tester, fixture);
    expect(find.byKey(const Key('observations-loading')), findsOneWidget);
    response.complete(jsonHttpResponse([]));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('No observations recorded yet.'), findsOneWidget);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
  });

  testWidgets('renders backend order, all labels, notes, and no nulls', (
    tester,
  ) async {
    final categories = [
      'general',
      'growth',
      'irrigation',
      'pest_or_disease_symptom',
      'soil',
      'other',
    ];
    final fixture = await observationUiFixture(
      (_) async => jsonHttpResponse([
        for (var index = 0; index < categories.length; index++)
          observationJson(
            20 - index,
            category: categories[index],
            notes: index == 0 ? 'සිංහල தமிழ் 🌱\nSecond line' : 'Note $index',
          ),
      ]),
    );
    await _pump(tester, fixture);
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
    expect(find.textContaining('සිංහල தமிழ்'), findsOneWidget);
    expect(find.text('null'), findsNothing);
    final cards = tester
        .widgetList<Card>(find.byType(Card))
        .where((card) => card.key is ValueKey<String>)
        .toList();
    expect((cards.first.key! as ValueKey<String>).value, 'observation-20');
    expect((cards.last.key! as ValueKey<String>).value, 'observation-15');
  });

  testWidgets('load more deduplicates overlap and advances by server count', (
    tester,
  ) async {
    final offsets = <String>[];
    final fixture = await observationUiFixture((request) async {
      final offset = request.url.queryParameters['offset']!;
      offsets.add(offset);
      if (offset == '0') {
        return jsonHttpResponse([
          for (var id = 40; id >= 21; id--) observationJson(id),
        ]);
      }
      if (offset == '20') {
        return jsonHttpResponse([
          observationJson(21),
          for (var id = 20; id >= 2; id--) observationJson(id),
        ]);
      }
      expect(offset, '40');
      return jsonHttpResponse([observationJson(1)]);
    });
    await _pump(tester, fixture, size: const Size(900, 3000));
    await tester.pumpAndSettle();
    final loadMore = find.byKey(const Key('observations-load-more'));
    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-21')), findsOneWidget);
    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();
    expect(offsets, ['0', '20', '40']);
    expect(find.byKey(const Key('observations-load-more')), findsNothing);
  });

  testWidgets('load more failure preserves list and Retry recovers', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      if (calls == 1) {
        return jsonHttpResponse([
          for (var id = 20; id >= 1; id--) observationJson(id),
        ]);
      }
      if (calls == 2) throw http.ClientException('private');
      return jsonHttpResponse([observationJson(21)]);
    });
    await _pump(tester, fixture, size: const Size(900, 2800));
    await tester.pumpAndSettle();
    final loadMore = find.byKey(const Key('observations-load-more'));
    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await tester.pumpAndSettle();
    await tester.fling(
      find.byKey(const Key('observations-content')),
      const Offset(0, 5000),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-20')), findsOneWidget);
    await tester.fling(
      find.byKey(const Key('observations-content')),
      const Offset(0, -5000),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Check your connection'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(find.text('Retry').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-21')), findsOneWidget);
  });

  testWidgets(
    'successful Refresh supersedes pending Load More and permits a new page',
    (tester) async {
      final stalePage = Completer<http.Response>();
      final offsets = <String>[];
      var firstPages = 0;
      var laterPages = 0;
      final fixture = await observationUiFixture((request) async {
        final offset = request.url.queryParameters['offset']!;
        offsets.add(offset);
        if (offset == '0') {
          firstPages++;
          final start = firstPages == 1 ? 40 : 140;
          return jsonHttpResponse([
            for (var id = start; id > start - 20; id--) observationJson(id),
          ]);
        }
        laterPages++;
        if (laterPages == 1) return stalePage.future;
        return jsonHttpResponse([observationJson(120, notes: 'New page')]);
      });
      await _pump(tester, fixture, size: const Size(900, 3000));
      await tester.pumpAndSettle();
      await _startLoadMore(tester);

      await tester.tap(find.byKey(const Key('observations-refresh')));
      await tester.pump();
      await tester.pump();
      final refreshedLoadMore = tester.widget<OutlinedButton>(
        find.byKey(const Key('observations-load-more')),
      );
      expect(refreshedLoadMore.onPressed, isNotNull);
      await tester.fling(
        find.byKey(const Key('observations-content')),
        const Offset(0, 5000),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('observation-140')), findsOneWidget);

      stalePage.complete(
        jsonHttpResponse([observationJson(20, notes: 'Obsolete page')]),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Obsolete page'), findsNothing);

      await _startLoadMore(tester);
      await tester.pumpAndSettle();
      expect(offsets, ['0', '20', '0', '20']);
      expect(find.text('New page'), findsOneWidget);
      expect(find.byKey(const ValueKey('observation-120')), findsOneWidget);
    },
  );

  testWidgets(
    'failed Refresh clears stale Load More and cached pagination recovers',
    (tester) async {
      final stalePage = Completer<http.Response>();
      final offsets = <String>[];
      var firstPages = 0;
      var laterPages = 0;
      final fixture = await observationUiFixture((request) async {
        final offset = request.url.queryParameters['offset']!;
        offsets.add(offset);
        if (offset == '0') {
          firstPages++;
          if (firstPages == 2) return http.Response('{}', 500);
          return jsonHttpResponse([
            for (var id = 40; id >= 21; id--) observationJson(id),
          ]);
        }
        laterPages++;
        if (laterPages == 1) return stalePage.future;
        return jsonHttpResponse([observationJson(20, notes: 'Recovered page')]);
      });
      await _pump(tester, fixture, size: const Size(900, 3000));
      await tester.pumpAndSettle();
      await _startLoadMore(tester);

      await tester.tap(find.byKey(const Key('observations-refresh')));
      await tester.pump();
      await tester.pump();
      final loadMore = find.byKey(const Key('observations-load-more'));
      await tester.scrollUntilVisible(
        loadMore,
        500,
        scrollable: find.byType(Scrollable).first,
      );
      final cachedLoadMore = tester.widget<OutlinedButton>(loadMore);
      expect(cachedLoadMore.onPressed, isNotNull);
      await tester.fling(
        find.byKey(const Key('observations-content')),
        const Offset(0, 5000),
        1000,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unable to load observations'),
        findsOneWidget,
      );

      stalePage.complete(
        jsonHttpResponse([observationJson(19, notes: 'Stale page')]),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Stale page'), findsNothing);

      await _startLoadMore(tester);
      await tester.pumpAndSettle();
      expect(offsets, ['0', '20', '0', '20']);
      expect(find.text('Recovered page'), findsOneWidget);
    },
  );

  testWidgets('refresh failure preserves verified observations and recovers', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      if (calls == 1) return jsonHttpResponse([observationJson(1)]);
      if (calls == 2) return http.Response('{}', 500);
      return jsonHttpResponse([observationJson(2)]);
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-1')), findsOneWidget);
    expect(find.textContaining('Unable to load observations'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('observation-1')), findsNothing);
  });

  testWidgets('parent 404 is unavailable and does not expose backend body', (
    tester,
  ) async {
    final fixture = await observationUiFixture(
      (_) async => http.Response('{"detail":"private"}', 404),
    );
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('observations-parent-unavailable')),
      findsOneWidget,
    );
    expect(find.textContaining('private'), findsNothing);
    expect(find.byKey(const Key('add-observation-button')), findsNothing);
  });

  testWidgets('logout during GET clears and closes protected route', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((request) async {
      if (request.url.path.endsWith('/logout')) return http.Response('', 204);
      return pending.future;
    });
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await fixture.session.logout(fixture.authService);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsNothing);
    pending.complete(jsonHttpResponse([observationJson(1, notes: 'Old data')]));
    await tester.pumpAndSettle();
    expect(find.text('Old data'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account replacement rejects delayed old-account GET', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await replaceObservationUiAccount(fixture);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsNothing);
    pending.complete(
      jsonHttpResponse([observationJson(1, notes: 'Old account data')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old account data'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('terminal 401 closes the protected timeline', (tester) async {
    var refreshes = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.url.path == '/api/v1/auth/refresh') refreshes += 1;
      return http.Response('{}', 401);
    });
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(find.byType(CropObservationsScreen), findsNothing);
    expect(fixture.session.isVerified, isFalse);
  });

  testWidgets('delayed success after disposal is ignored', (tester) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await _pump(tester, fixture);
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    pending.complete(jsonHttpResponse([observationJson(1)]));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'uncertain POST blocks Add after failed inspection and retry unlocks safely',
    (tester) async {
      var gets = 0;
      var posts = 0;
      final fixture = await observationUiFixture((request) async {
        if (request.method == 'POST') {
          posts += 1;
          return http.Response('{}', 500);
        }
        gets += 1;
        if (gets == 1) {
          return jsonHttpResponse([observationJson(1, notes: 'Verified')]);
        }
        if (gets == 2) return http.Response('{}', 500);
        return jsonHttpResponse([observationJson(2, notes: 'Current data')]);
      });
      await _pump(tester, fixture);
      await tester.pumpAndSettle();

      await _submitObservation(tester);
      expect(posts, 1);
      await _returnForInspection(tester);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('authoritative refresh is required'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Unable to load observations'),
        findsOneWidget,
      );
      final add = tester.widget<FloatingActionButton>(
        find.byKey(const Key('add-observation-button')),
      );
      expect(add.onPressed, isNull);
      expect(
        find.byKey(const Key('empty-add-observation-button')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('retry-observation-inspection')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('add-observation-button')));
      await tester.pump();
      expect(find.byType(CropObservationsScreen), findsOneWidget);
      expect(posts, 1);

      await tester.tap(find.byKey(const Key('retry-observation-inspection')));
      await tester.pumpAndSettle();
      expect(find.text('Current data'), findsOneWidget);
      expect(find.textContaining('may have been saved'), findsOneWidget);
      expect(find.textContaining('review existing entries'), findsOneWidget);
      expect(
        tester
            .widget<FloatingActionButton>(
              find.byKey(const Key('add-observation-button')),
            )
            .onPressed,
        isNotNull,
      );
      expect(posts, 1);
    },
  );

  testWidgets(
    'empty timeline keeps uncertainty visible until successful inspection',
    (tester) async {
      var gets = 0;
      var posts = 0;
      final fixture = await observationUiFixture((request) async {
        if (request.method == 'POST') {
          posts += 1;
          return http.Response('{}', 500);
        }
        gets += 1;
        if (gets == 1 || gets == 3) return jsonHttpResponse([]);
        return http.Response('{}', 500);
      });
      await _pump(tester, fixture);
      await tester.pumpAndSettle();
      await _submitObservation(tester, addKey: 'empty-add-observation-button');
      await _returnForInspection(tester);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('observation-inspection-error')),
        findsOneWidget,
      );
      expect(
        find.textContaining('authoritative refresh is required'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Unable to load observations'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FloatingActionButton>(
              find.byKey(const Key('add-observation-button')),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.byKey(const Key('empty-add-observation-button')),
        findsNothing,
      );

      await tester.tap(find.byKey(const Key('retry-observation-inspection')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('observations-empty')), findsOneWidget);
      expect(
        tester
            .widget<FloatingActionButton>(
              find.byKey(const Key('add-observation-button')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('empty-add-observation-button')),
            )
            .onPressed,
        isNotNull,
      );
      expect(posts, 1);
    },
  );

  testWidgets('pre-mutation GET cannot satisfy uncertain inspection', (
    tester,
  ) async {
    final olderGet = Completer<http.Response>();
    final freshInspection = Completer<http.Response>();
    var gets = 0;
    var posts = 0;
    final fixture = await observationUiFixture((request) {
      if (request.method == 'POST') {
        posts += 1;
        return Future.value(http.Response('{}', 500));
      }
      gets += 1;
      return switch (gets) {
        1 => Future.value(
          jsonHttpResponse([observationJson(1, notes: 'Initial')]),
        ),
        2 => olderGet.future,
        3 => freshInspection.future,
        _ => Future.value(
          jsonHttpResponse([observationJson(4, notes: 'Inspected')]),
        ),
      };
    }, timeout: const Duration(days: 1));
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pump();
    expect(gets, 2);

    await _submitObservation(tester);
    await _returnForInspection(tester);
    await tester.pump();
    expect(gets, 2);

    olderGet.complete(
      jsonHttpResponse([observationJson(2, notes: 'Older refresh')]),
    );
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
      tester
          .widget<FloatingActionButton>(
            find.byKey(const Key('add-observation-button')),
          )
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('retry-observation-inspection')));
    await tester.pumpAndSettle();
    expect(gets, 4);
    expect(find.text('Inspected'), findsOneWidget);
    expect(
      tester
          .widget<FloatingActionButton>(
            find.byKey(const Key('add-observation-button')),
          )
          .onPressed,
      isNotNull,
    );
    expect(posts, 1);
  });

  testWidgets('confirmed POST remains confirmed when refresh fails', (
    tester,
  ) async {
    var gets = 0;
    var posts = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.method == 'POST') {
        posts += 1;
        return jsonHttpResponse(
          observationJson(9, category: 'general', notes: 'Field note'),
          status: 201,
        );
      }
      gets += 1;
      if (gets == 1) return jsonHttpResponse([observationJson(1)]);
      return http.Response('{}', 500);
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    await _submitObservation(tester);
    await tester.pumpAndSettle();

    expect(posts, 1);
    expect(
      find.textContaining(
        'Observation saved, but the timeline could not be refreshed',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Unable to load observations'), findsOneWidget);
    expect(find.textContaining('may have been saved'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('account replacement during inspection rejects delayed data', (
    tester,
  ) async {
    final inspection = Completer<http.Response>();
    var gets = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.method == 'POST') return http.Response('{}', 500);
      gets += 1;
      if (gets == 1) return jsonHttpResponse([observationJson(1)]);
      return inspection.future;
    });
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _submitObservation(tester);
    await _returnForInspection(tester);
    await tester.pump();
    await replaceObservationUiAccount(fixture);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsNothing);
    inspection.complete(
      jsonHttpResponse([observationJson(7, notes: 'Old inspection')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old inspection'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('logout during inspection rejects delayed data', (tester) async {
    final inspection = Completer<http.Response>();
    var gets = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.url.path.endsWith('/logout')) return http.Response('', 204);
      if (request.method == 'POST') return http.Response('{}', 500);
      gets += 1;
      if (gets == 1) return jsonHttpResponse([observationJson(1)]);
      return inspection.future;
    });
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _submitObservation(tester);
    await _returnForInspection(tester);
    await tester.pump();
    await fixture.session.logout(fixture.authService);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsNothing);
    inspection.complete(
      jsonHttpResponse([observationJson(8, notes: 'Logged out inspection')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Logged out inspection'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposal during inspection ignores delayed response', (
    tester,
  ) async {
    final inspection = Completer<http.Response>();
    var gets = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.method == 'POST') return http.Response('{}', 500);
      gets += 1;
      if (gets == 1) return jsonHttpResponse([observationJson(1)]);
      return inspection.future;
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    await _submitObservation(tester);
    await _returnForInspection(tester);
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    inspection.complete(
      jsonHttpResponse([observationJson(9, notes: 'Disposed inspection')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Disposed inspection'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final config in [
    (const Size(320, 700), 1.0),
    (const Size(1500, 1000), 1.0),
    (const Size(900, 1400), 1.8),
  ]) {
    testWidgets('responsive timeline ${config.$1} scale ${config.$2}', (
      tester,
    ) async {
      final fixture = await observationUiFixture(
        (_) async => jsonHttpResponse([
          observationJson(1, notes: ('தமிழ் සිංහල English 🌾 ' * 20).trim()),
        ]),
      );
      await _pump(tester, fixture, size: config.$1, textScale: config.$2);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('observations-content')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _submitObservation(
  WidgetTester tester, {
  String addKey = 'add-observation-button',
}) async {
  await tester.tap(find.byKey(Key(addKey)));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('observation-date-field')),
    '2026-11-29',
  );
  await tester.tap(find.byKey(const Key('observation-category-field')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('General').last);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('observation-notes-field')),
    'Field note',
  );
  await tester.tap(find.byKey(const Key('save-observation-button')));
  await tester.pumpAndSettle();
}

Future<void> _startLoadMore(WidgetTester tester) async {
  final loadMore = find.byKey(const Key('observations-load-more'));
  await tester.scrollUntilVisible(
    loadMore,
    500,
    scrollable: find.byType(Scrollable).first,
  );
  tester.widget<OutlinedButton>(loadMore).onPressed!();
  await tester.pump();
}

Future<void> _returnForInspection(WidgetTester tester) async {
  final inspect = find.byKey(const Key('inspect-observations-button'));
  tester.widget<FilledButton>(inspect).onPressed!();
  await tester.pump();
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
      home: CropObservationsScreen(
        cropCycleId: 12,
        cropLabel: 'Tomato',
        observationService: fixture.service,
        session: fixture.session,
      ),
    ),
  );
}

class _Host extends StatelessWidget {
  const _Host({required this.fixture});
  final ObservationUiFixture fixture;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CropObservationsScreen(
            cropCycleId: 12,
            observationService: fixture.service,
            session: fixture.session,
          ),
        ),
      ),
      child: const Text('Open'),
    ),
  );
}
