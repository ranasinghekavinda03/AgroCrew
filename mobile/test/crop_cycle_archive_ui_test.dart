import 'dart:async';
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
      expect(
        find.byKey(const Key('crop-cycle-mutation-error')),
        findsOneWidget,
      );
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

  testWidgets('Archive and Restore cancellation dispatch zero mutations', (
    tester,
  ) async {
    var archived = false;
    var mutations = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: archived, version: 3));
      }
      mutations++;
      throw StateError('Cancellation must not dispatch a mutation.');
    });
    await _pumpDetails(tester, fixture);
    await _scrollToDetailsAction(tester, 'archive-crop-cycle-button');
    await tester.tap(find.byKey(const Key('archive-crop-cycle-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive-crop-cycle-cancel')));
    await tester.pumpAndSettle();
    expect(mutations, 0);

    archived = true;
    await tester.tap(find.byKey(const Key('crop-cycle-details-refresh')));
    await tester.pumpAndSettle();
    await _scrollToDetailsAction(tester, 'restore-crop-cycle-button');
    await tester.tap(find.byKey(const Key('restore-crop-cycle-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('restore-crop-cycle-cancel')));
    await tester.pumpAndSettle();
    expect(mutations, 0);
  });

  testWidgets('archived pagination uses raw offsets, deduplicates, and stops', (
    tester,
  ) async {
    final offsets = <int>[];
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/farms') return _response([]);
      final offset = int.parse(request.url.queryParameters['offset']!);
      offsets.add(offset);
      if (offset == 0) {
        return _response([
          for (var id = 1; id <= 20; id++)
            _crop(id, archived: true, version: 2),
        ]);
      }
      if (offset == 20) {
        return _response([
          _crop(20, archived: true, version: 2),
          for (var id = 21; id <= 39; id++)
            _crop(id, archived: true, version: 2),
        ]);
      }
      return _response([
        for (var id = 40; id <= 44; id++) _crop(id, archived: true, version: 2),
      ]);
    });
    await _pumpCollection(tester, fixture);
    await tester.tap(find.text('Archived'));
    await tester.pumpAndSettle();
    await _tapLoadMore(tester);
    await _tapLoadMore(tester);

    expect(offsets.where((offset) => offset == 0).length, 2);
    expect(offsets, containsAllInOrder([0, 20, 40]));
    await tester.scrollUntilVisible(
      find.byKey(const Key('crop-cycle-card-20')),
      -400,
      scrollable: _cropListScrollable(),
    );
    expect(find.byKey(const Key('crop-cycle-card-20')), findsOneWidget);
    expect(find.byKey(const Key('crop-cycles-load-more')), findsNothing);
  });

  testWidgets('late Active response cannot replace selected Archived data', (
    tester,
  ) async {
    final active = Completer<http.Response>();
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/farms') return _response([]);
      if (request.url.queryParameters['archived'] == 'false') {
        return active.future;
      }
      return _response([_crop(22, archived: true, version: 4)]);
    });
    await tester.pumpWidget(MaterialApp(home: _collection(fixture)));
    await tester.pump();
    await tester.tap(find.text('Archived'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('crop-cycle-card-22')), findsOneWidget);

    active.complete(_response([_crop(11, archived: false, version: 1)]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('crop-cycle-card-22')), findsOneWidget);
    expect(find.byKey(const Key('crop-cycle-card-11')), findsNothing);
  });

  testWidgets('refresh supersedes pending archived Load More', (tester) async {
    final paging = Completer<http.Response>();
    var firstPages = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/farms') return _response([]);
      final archived = request.url.queryParameters['archived'] == 'true';
      if (!archived) return _response([]);
      final offset = int.parse(request.url.queryParameters['offset']!);
      if (offset == 20) return paging.future;
      firstPages++;
      final start = firstPages == 1 ? 1 : 101;
      return _response([
        for (var id = start; id < start + 20; id++)
          _crop(id, archived: true, version: 2),
      ]);
    });
    await _pumpCollection(tester, fixture);
    await tester.tap(find.text('Archived'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('crop-cycles-load-more')),
      500,
      scrollable: _cropListScrollable(),
    );
    await tester.tap(find.byKey(const Key('crop-cycles-load-more')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('crop-cycles-refresh')));
    await tester.pumpAndSettle();
    paging.complete(_response([_crop(50, archived: true, version: 2)]));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('crop-cycle-card-101')),
      -500,
      scrollable: _cropListScrollable(),
    );
    expect(find.byKey(const Key('crop-cycle-card-101')), findsOneWidget);
    expect(find.byKey(const Key('crop-cycle-card-50')), findsNothing);
  });

  testWidgets('HTTP 409 locks the stale action until authoritative refresh', (
    tester,
  ) async {
    var gets = 0;
    var puts = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        gets++;
        return _response(_crop(7, archived: false, version: gets == 1 ? 3 : 4));
      }
      puts++;
      return _response({'detail': 'private'}, status: 409);
    });
    await _pumpDetails(tester, fixture);
    await _confirmLifecycle(tester, 'archive');
    expect(puts, 1);
    await _scrollDetailsToTop(tester);
    expect(find.textContaining('version changed'), findsOneWidget);
    expect(find.byKey(const Key('archive-crop-cycle-button')), findsNothing);

    await _scrollToDetailsAction(tester, 'inspect-after-delete-button');
    await tester.tap(find.byKey(const Key('inspect-after-delete-button')));
    await tester.pumpAndSettle();
    expect(gets, 2);
    expect(find.byKey(const Key('archive-crop-cycle-button')), findsOneWidget);
    expect(puts, 1);
  });

  testWidgets('malformed HTTP 200 is ambiguous and never auto-replayed', (
    tester,
  ) async {
    var puts = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: false, version: 3));
      }
      puts++;
      return _response(_crop(99, archived: true, version: 4));
    });
    await _pumpDetails(tester, fixture);
    await _confirmLifecycle(tester, 'archive');

    expect(puts, 1);
    await _scrollDetailsToTop(tester);
    expect(find.byKey(const Key('crop-cycle-mutation-error')), findsOneWidget);
    expect(find.byKey(const Key('archive-crop-cycle-button')), findsNothing);
  });

  testWidgets('failed Restore inspection remains locked', (tester) async {
    var gets = 0;
    var deletes = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        gets++;
        if (gets > 1) return _response({'detail': 'private'}, status: 500);
        return _response(_crop(7, archived: true, version: 5));
      }
      deletes++;
      return _response({'detail': 'private'}, status: 500);
    });
    await _pumpDetails(tester, fixture);
    await _confirmLifecycle(tester, 'restore');
    await _scrollToDetailsAction(tester, 'inspect-after-delete-button');
    await tester.tap(find.byKey(const Key('inspect-after-delete-button')));
    await tester.pumpAndSettle();

    expect(deletes, 1);
    expect(gets, 2);
    expect(find.byKey(const Key('restore-crop-cycle-button')), findsNothing);
    await _scrollToDetailsAction(tester, 'inspect-after-delete-button');
    expect(
      find.byKey(const Key('inspect-after-delete-button')),
      findsOneWidget,
    );
  });

  testWidgets('pending Archive blocks back and conflicting controls', (
    tester,
  ) async {
    final mutation = Completer<http.Response>();
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: false, version: 3));
      }
      return mutation.future;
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
    await _confirmLifecycle(tester, 'archive', settle: false);
    await tester.pump();

    final edit = tester.widget<FilledButton>(
      find.byKey(const Key('edit-crop-cycle-button')),
    );
    final delete = tester.widget<OutlinedButton>(
      find.byKey(const Key('delete-crop-cycle-button')),
    );
    expect(edit.onPressed, isNull);
    expect(delete.onPressed, isNull);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(CropCycleDetailsScreen), findsOneWidget);

    mutation.complete(_response(_crop(7, archived: true, version: 4)));
    await tester.pumpAndSettle();
  });

  testWidgets('account replacement rejects a delayed Restore result', (
    tester,
  ) async {
    final mutation = Completer<http.Response>();
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: true, version: 5));
      }
      return mutation.future;
    });
    await _pumpDetails(tester, fixture);
    await _confirmLifecycle(tester, 'restore', settle: false);
    await _replaceSession(fixture.session);
    await tester.pump();
    mutation.complete(_response(_crop(7, archived: false, version: 6)));
    await tester.pump();
    await tester.pump();

    expect(find.text('Crop cycle restored successfully.'), findsNothing);
  });

  testWidgets('archived collection rejects delayed old-account GET', (
    tester,
  ) async {
    final archived = Completer<http.Response>();
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/farms') return _response([]);
      if (request.url.queryParameters['archived'] == 'true') {
        return archived.future;
      }
      return _response([]);
    });
    await _pumpCollection(tester, fixture);
    await tester.tap(find.text('Archived'));
    await tester.pump();
    await _replaceSession(fixture.session);
    await tester.pump();
    archived.complete(_response([_crop(7, archived: true, version: 2)]));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('crop-cycle-card-7')), findsNothing);
  });

  testWidgets('archived collection fits 320px with large long labels', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/farms') {
        return _response([_farm(3, 'Very Long Multilingual Farm Name')]);
      }
      return _response([_crop(7, archived: true, version: 123)]);
    });
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: MaterialApp(home: _collection(fixture)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('archived-crop-cycle-7')), findsOneWidget);
  });

  for (final archived in [false, true]) {
    testWidgets(
      'HTTP 409 ${archived ? 'Restore' : 'Archive'} visible Return preserves lifecycleConflict',
      (tester) async {
        final fixture = await _fixture((request) async {
          if (request.method == 'GET') {
            return _response(_crop(7, archived: archived, version: 5));
          }
          return _response({'detail': 'private'}, status: 409);
        });
        await _openDetailsHost(tester, fixture);
        await _confirmLifecycle(tester, archived ? 'restore' : 'archive');
        await _scrollToDetailsAction(
          tester,
          'return-after-uncertain-delete-button',
        );
        await tester.tap(
          find.byKey(const Key('return-after-uncertain-delete-button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('result:lifecycleConflict'), findsOneWidget);
      },
    );
  }

  testWidgets('HTTP 409 System Back preserves lifecycleConflict', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: false, version: 5));
      }
      return _response({'detail': 'private'}, status: 409);
    });
    await _openDetailsHost(tester, fixture);
    await _confirmLifecycle(tester, 'archive');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('result:lifecycleConflict'), findsOneWidget);
  });

  testWidgets('ambiguous Archive visible Return preserves uncertain', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      if (request.method == 'GET') {
        return _response(_crop(7, archived: false, version: 5));
      }
      return _response({'detail': 'private'}, status: 500);
    });
    await _openDetailsHost(tester, fixture);
    await _confirmLifecycle(tester, 'archive');
    await _scrollToDetailsAction(
      tester,
      'return-after-uncertain-delete-button',
    );
    await tester.tap(
      find.byKey(const Key('return-after-uncertain-delete-button')),
    );
    await tester.pumpAndSettle();

    expect(find.text('result:uncertain'), findsOneWidget);
  });

  testWidgets('initial lifecycle 404 visible Return reports unavailable', (
    tester,
  ) async {
    final fixture = await _fixture(
      (_) async => _response({'detail': 'private'}, status: 404),
    );
    await _openDetailsHost(tester, fixture);
    await tester.tap(find.byKey(const Key('return-to-crop-cycles-button')));
    await tester.pumpAndSettle();

    expect(find.text('result:unavailable'), findsOneWidget);
    expect(find.text('result:uncertain'), findsNothing);
  });

  for (final archived in [false, true]) {
    testWidgets(
      'confirmed ${archived ? 'Restore' : 'Archive'} returns its typed result',
      (tester) async {
        final fixture = await _fixture((request) async {
          if (request.method == 'GET') {
            return _response(_crop(7, archived: archived, version: 5));
          }
          return _response(_crop(7, archived: !archived, version: 6));
        });
        await _openDetailsHost(tester, fixture);
        await _confirmLifecycle(tester, archived ? 'restore' : 'archive');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(
          find.text('result:${archived ? 'restored' : 'archived'}'),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('parent shows conflict-specific Snackbar after visible Return', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/farms') return _response([]);
      if (request.url.path == '/api/v1/crops' && request.method == 'GET') {
        return _response([_crop(7, archived: false, version: 5)]);
      }
      if (request.url.path == '/api/v1/crops/7' && request.method == 'GET') {
        return _response(_crop(7, archived: false, version: 5));
      }
      return _response({'detail': 'private'}, status: 409);
    });
    await _pumpCollection(tester, fixture);
    await tester.tap(find.byKey(const Key('open-crop-cycle-7')));
    await tester.pumpAndSettle();
    await _confirmLifecycle(tester, 'archive');
    await _scrollToDetailsAction(
      tester,
      'return-after-uncertain-delete-button',
    );
    await tester.tap(
      find.byKey(const Key('return-after-uncertain-delete-button')),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('rejected because the crop cycle changed'),
      findsOneWidget,
    );
    expect(find.textContaining('outcome was not confirmed'), findsNothing);
  });

  testWidgets('archive reverification hides Add until unarchived response', (
    tester,
  ) async {
    final recheck = Completer<http.Response>();
    var lifecycleGets = 0;
    var posts = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'POST') posts++;
      if (request.url.path == '/api/v1/crops/7') {
        lifecycleGets++;
        if (lifecycleGets == 1) {
          return _response(_crop(7, archived: false, version: 2));
        }
        return recheck.future;
      }
      return _response([_observation(1)]);
    });
    await _pumpObservations(tester, fixture);
    expect(find.byKey(const Key('add-observation-button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.byKey(const Key('observation-archive-state-loading')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('add-observation-button')), findsNothing);
    expect(posts, 0);

    recheck.complete(_response(_crop(7, archived: false, version: 3)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add-observation-button')), findsOneWidget);
    expect(posts, 0);
  });

  testWidgets('archive reverification to archived keeps history read-only', (
    tester,
  ) async {
    var lifecycleGets = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        lifecycleGets++;
        return _response(
          _crop(7, archived: lifecycleGets > 1, version: lifecycleGets + 1),
        );
      }
      return _response([_observation(1)]);
    });
    await _pumpObservations(tester, fixture);
    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('observation-1')), findsOneWidget);
    expect(find.byKey(const Key('add-observation-button')), findsNothing);
    expect(
      find.byKey(const Key('archived-observations-read-only')),
      findsOneWidget,
    );
  });

  testWidgets('failed archive recheck leaves Retry and Add unavailable', (
    tester,
  ) async {
    var lifecycleGets = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        lifecycleGets++;
        if (lifecycleGets == 1) {
          return _response(_crop(7, archived: false, version: 2));
        }
        return _response({'detail': 'private'}, status: 500);
      }
      return _response([_observation(1)]);
    });
    await _pumpObservations(tester, fixture);
    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('add-observation-button')), findsNothing);
    expect(find.textContaining('could not be verified'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('account replacement during archive recheck never restores Add', (
    tester,
  ) async {
    final recheck = Completer<http.Response>();
    var lifecycleGets = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        lifecycleGets++;
        if (lifecycleGets == 1) {
          return _response(_crop(7, archived: false, version: 2));
        }
        return recheck.future;
      }
      return _response([_observation(1)]);
    });
    await _pumpObservations(tester, fixture);
    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pump();
    await _replaceSession(fixture.session);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    recheck.complete(_response(_crop(7, archived: false, version: 3)));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('add-observation-button')), findsNothing);
  });
}

MyCropCyclesScreen _collection(_Fixture fixture) => MyCropCyclesScreen(
  cropCycleService: fixture.crops,
  cropCycleArchiveService: fixture.archive,
  farmService: fixture.farms,
  session: fixture.session,
);

Future<void> _pumpCollection(WidgetTester tester, _Fixture fixture) async {
  await tester.pumpWidget(MaterialApp(home: _collection(fixture)));
  await tester.pumpAndSettle();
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

Future<void> _openDetailsHost(WidgetTester tester, _Fixture fixture) async {
  await tester.pumpWidget(
    MaterialApp(home: _DetailsResultHost(fixture: fixture)),
  );
  await tester.tap(find.byKey(const Key('open-details-host')));
  await tester.pumpAndSettle();
}

Future<void> _pumpObservations(WidgetTester tester, _Fixture fixture) async {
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
}

Future<void> _confirmLifecycle(
  WidgetTester tester,
  String action, {
  bool settle = true,
}) async {
  await _scrollToDetailsAction(tester, '$action-crop-cycle-button');
  await tester.tap(find.byKey(Key('$action-crop-cycle-button')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('$action-crop-cycle-confirm')));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _tapLoadMore(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(const Key('crop-cycles-load-more')),
    500,
    scrollable: _cropListScrollable(),
  );
  await tester.tap(find.byKey(const Key('crop-cycles-load-more')));
  await tester.pumpAndSettle();
}

Finder _cropListScrollable() => find
    .descendant(
      of: find.byKey(const Key('crop-cycles-list')),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _replaceSession(AuthSession session) async {
  final now = DateTime.utc(2026, 12, 7, 12);
  await session.establishVerified(
    LoginResponse(
      accessToken: 'replacement-access',
      refreshToken: 'replacement-refresh',
      issuedAt: now,
      expiresIn: const Duration(hours: 1),
      refreshExpiresIn: const Duration(days: 1),
    ),
    UserProfile(
      id: 2,
      email: 'replacement@example.com',
      name: 'Replacement',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: now,
    ),
  );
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

Future<void> _scrollDetailsToTop(WidgetTester tester) async {
  await tester.fling(
    find.byKey(const Key('crop-cycle-details-content')),
    const Offset(0, 2000),
    3000,
  );
  await tester.pumpAndSettle();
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

class _DetailsResultHost extends StatefulWidget {
  const _DetailsResultHost({required this.fixture});

  final _Fixture fixture;

  @override
  State<_DetailsResultHost> createState() => _DetailsResultHostState();
}

class _DetailsResultHostState extends State<_DetailsResultHost> {
  CropCycleDetailsResult? _result;

  Future<void> _open() async {
    final result = await Navigator.of(context).push<CropCycleDetailsResult>(
      MaterialPageRoute(
        builder: (_) => CropCycleDetailsScreen(
          cropCycleService: widget.fixture.crops,
          cropCycleArchiveService: widget.fixture.archive,
          session: widget.fixture.session,
          cropCycleId: 7,
        ),
      ),
    );
    if (mounted) setState(() => _result = result);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('result:${_result?.name ?? 'none'}'),
          FilledButton(
            key: const Key('open-details-host'),
            onPressed: _open,
            child: const Text('Open Details'),
          ),
        ],
      ),
    ),
  );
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
