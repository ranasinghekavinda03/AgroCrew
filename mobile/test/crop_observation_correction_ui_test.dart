import 'dart:convert';
import 'dart:async';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_cycle_archive_service.dart';
import 'package:agrocrew/features/crops/data/crop_observation_correction_service.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation_correction.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation.dart';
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
        .widget<FilledButton>(find.byKey(const Key('save-correction-button')))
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
        .widget<FilledButton>(find.byKey(const Key('save-correction-button')))
        .onPressed!();
    await tester.pump();

    expect(
      find.text('Reason must be 2,000 Unicode characters or fewer.'),
      findsOneWidget,
    );
    expect(posts, 0);
  });

  testWidgets('archived form permits typed Cancel and system Back', (
    tester,
  ) async {
    final fixture = await _fixture(
      (_) async => _jsonResponse(_cropCycle(archived: true)),
    );
    await _pumpFormHost(tester, fixture);

    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('save-correction-button')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('save-correction-button')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('cancel-correction-button')));
    await tester.pumpAndSettle();
    expect(find.text('Result: cancelled'), findsOneWidget);

    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Result: cancelled'), findsOneWidget);
  });

  testWidgets('failed lifecycle verification permits safe cancellation', (
    tester,
  ) async {
    var posts = 0;
    final fixture = await _fixture((request) async {
      if (request.method == 'POST') posts += 1;
      return http.Response('{}', 500);
    });
    await _pumpFormHost(tester, fixture);
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('correction-lifecycle-error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancel-correction-button')));
    await tester.pumpAndSettle();
    expect(find.text('Result: cancelled'), findsOneWidget);
    expect(posts, 0);
  });

  testWidgets(
    'pending lifecycle GET does not trap and late result is ignored',
    (tester) async {
      final lifecycle = Completer<http.Response>();
      final fixture = await _fixture((_) => lifecycle.future);
      await _pumpFormHost(tester, fixture);
      await tester.tap(find.text('Open form'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextButton>(
              find.byKey(const Key('cancel-correction-button')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const Key('cancel-correction-button')));
      await tester.pumpAndSettle();
      expect(find.text('Result: cancelled'), findsOneWidget);

      lifecycle.complete(_jsonResponse(_cropCycle()));
      await tester.pumpAndSettle();
      expect(find.byType(AddCropObservationCorrectionScreen), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pending POST blocks duplicate submission, Cancel, and Back', (
    tester,
  ) async {
    final post = Completer<http.Response>();
    var posts = 0;
    var uuidCalls = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      posts += 1;
      return post.future;
    });
    await _pumpFormHost(
      tester,
      fixture,
      uuidGenerator: () {
        uuidCalls += 1;
        return _uuid;
      },
    );
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
    await _submitForm(tester, reason: 'Pending correction');
    await tester.pump();

    expect(posts, 1);
    expect(uuidCalls, 1);
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('cancel-correction-button')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('save-correction-button')))
          .onPressed,
      isNull,
    );
    await tester.pageBack();
    await tester.pump();
    expect(find.byType(AddCropObservationCorrectionScreen), findsOneWidget);

    post.complete(
      _jsonResponse(
        _correction(
          31,
          date: '2026-11-20',
          notes: 'Original note',
          reason: 'Pending correction',
        ),
        status: 201,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Result: confirmed'), findsOneWidget);
    expect(posts, 1);
  });

  testWidgets('ambiguous POST requires explicit inspection path', (
    tester,
  ) async {
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      return http.Response('{}', 500);
    });
    await _pumpFormHost(tester, fixture);
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
    await _submitForm(tester, reason: 'Uncertain correction');
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('inspect-correction-history-button')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('cancel-correction-button')))
          .onPressed,
      isNull,
    );
    await tester.pageBack();
    await tester.pump();
    expect(find.byType(AddCropObservationCorrectionScreen), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('inspect-correction-history-button')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Result: uncertain'), findsOneWidget);
  });

  testWidgets('HTTP 409 requires history refresh and blocks another Save', (
    tester,
  ) async {
    var posts = 0;
    var uuidCalls = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      posts += 1;
      return http.Response('{}', 409);
    });
    await _pumpFormHost(
      tester,
      fixture,
      uuidGenerator: () {
        uuidCalls += 1;
        return _uuid;
      },
    );
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
    await _submitForm(tester, reason: 'Conflicting correction');
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('refresh-conflicted-history-button')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('save-correction-button')), findsNothing);
    expect(posts, 1);
    expect(uuidCalls, 1);
    tester
        .widget<FilledButton>(
          find.byKey(const Key('refresh-conflicted-history-button')),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('Result: conflict'), findsOneWidget);
  });

  testWidgets(
    'confirmed creation stays locked after failed refresh then unlocks on Retry',
    (tester) async {
      var historyGets = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path == '/api/v1/crops/7') {
          return _jsonResponse(_cropCycle());
        }
        if (request.method == 'POST') {
          return _jsonResponse(
            _correction(
              31,
              date: '2026-11-20',
              notes: 'Original note',
              reason: 'Confirmed correction',
            ),
            status: 201,
          );
        }
        historyGets += 1;
        if (historyGets == 1) return _jsonResponse(_history());
        if (historyGets == 2) return http.Response('{}', 500);
        final correction = _correction(
          31,
          date: '2026-11-20',
          notes: 'Original note',
          reason: 'Confirmed correction',
        );
        return _jsonResponse(
          _history(
            corrections: [correction],
            latest: {
              ..._latestCorrection(31, notes: 'Original note'),
              'observation_date': '2026-11-20',
              'category': 'general',
            },
          ),
        );
      });
      await _pumpHistory(tester, fixture);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('create-correction-button')));
      await tester.pumpAndSettle();
      await _submitForm(tester, reason: 'Confirmed correction');
      await tester.pumpAndSettle();

      expect(find.textContaining('Correction saved'), findsOneWidget);
      expect(
        find.byKey(const Key('correction-history-refresh-error')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('create-correction-button')), findsNothing);

      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('correction-history-refresh-error')),
          matching: find.text('Retry'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('create-correction-button')), findsOneWidget);
      expect(find.text('Current correction #31'), findsOneWidget);
    },
  );

  testWidgets('regular refresh failure preserves records but locks mutation', (
    tester,
  ) async {
    var historyGets = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      historyGets += 1;
      return historyGets == 1
          ? _jsonResponse(_history())
          : http.Response('{}', 500);
    });
    await _pumpHistory(tester, fixture);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('create-correction-button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('correction-history-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('correction-original-card')), findsOneWidget);
    expect(
      find.byKey(const Key('correction-history-refresh-error')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('create-correction-button')), findsNothing);
  });

  testWidgets(
    'failed ambiguous inspection stays locked and successful Retry is honest',
    (tester) async {
      var historyGets = 0;
      var posts = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path == '/api/v1/crops/7') {
          return _jsonResponse(_cropCycle());
        }
        if (request.method == 'POST') {
          posts += 1;
          return http.Response('{}', 500);
        }
        historyGets += 1;
        if (historyGets == 1) return _jsonResponse(_history());
        if (historyGets == 2) return http.Response('{}', 500);
        return _jsonResponse(_history());
      });
      await _pumpHistory(tester, fixture);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('create-correction-button')));
      await tester.pumpAndSettle();
      await _submitForm(tester, reason: 'Uncertain correction');
      await tester.pumpAndSettle();
      tester
          .widget<FilledButton>(
            find.byKey(const Key('inspect-correction-history-button')),
          )
          .onPressed!();
      await tester.pumpAndSettle();

      expect(posts, 1);
      expect(
        find.byKey(const Key('correction-history-inspection-required')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('create-correction-button')), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('correction-history-refresh-error')),
          matching: find.text('Retry'),
        ),
      );
      await tester.pumpAndSettle();
      expect(posts, 1);
      expect(
        find.textContaining('cannot prove whether the earlier idempotency key'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('create-correction-button')), findsOneWidget);
    },
  );

  testWidgets('refresh supersedes pending Load More without stale mutation', (
    tester,
  ) async {
    final oldLoadMore = Completer<http.Response>();
    final offsets = <int>[];
    var firstPages = 0;
    var pageTwentyCalls = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      final offset = int.parse(request.url.queryParameters['offset']!);
      offsets.add(offset);
      if (offset == 0) {
        firstPages += 1;
        return firstPages == 1
            ? _jsonResponse(
                _history(
                  corrections: _correctionPage(1, 20),
                  latest: _latestCorrection(40),
                ),
              )
            : _jsonResponse(
                _history(
                  corrections: _correctionPage(101, 20),
                  latest: _latestCorrection(140),
                ),
              );
      }
      pageTwentyCalls += 1;
      if (pageTwentyCalls == 1) return oldLoadMore.future;
      return _jsonResponse(
        _history(
          corrections: _correctionPage(121, 1),
          latest: _latestCorrection(140),
          offset: 20,
        ),
      );
    });
    await _pumpHistory(tester, fixture);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('correction-load-more')),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('correction-load-more')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('correction-history-refresh')));
    await tester.pumpAndSettle();

    expect(find.text('Loading...'), findsNothing);
    expect(find.byKey(const Key('correction-load-more')), findsOneWidget);
    oldLoadMore.complete(
      _jsonResponse(
        _history(
          corrections: _correctionPage(21, 20),
          latest: _latestCorrection(40),
          offset: 20,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('correction-card-21')), findsNothing);

    await tester.tap(find.byKey(const Key('correction-load-more')));
    await tester.pumpAndSettle();
    expect(offsets, [0, 20, 0, 20]);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('correction-card-121')),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('correction-card-121')), findsOneWidget);
  });

  testWidgets('failed Refresh also releases superseded Load More state', (
    tester,
  ) async {
    final oldLoadMore = Completer<http.Response>();
    var firstPages = 0;
    var pageTwentyCalls = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      final offset = int.parse(request.url.queryParameters['offset']!);
      if (offset == 0) {
        firstPages += 1;
        return firstPages == 1
            ? _jsonResponse(
                _history(
                  corrections: _correctionPage(1, 20),
                  latest: _latestCorrection(40),
                ),
              )
            : http.Response('{}', 500);
      }
      pageTwentyCalls += 1;
      if (pageTwentyCalls == 1) return oldLoadMore.future;
      return _jsonResponse(
        _history(
          corrections: _correctionPage(21, 1),
          latest: _latestCorrection(40),
          offset: 20,
        ),
      );
    });
    await _pumpHistory(tester, fixture);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('correction-load-more')),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('correction-load-more')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('correction-history-refresh')));
    await tester.pumpAndSettle();
    expect(find.text('Loading...'), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('correction-load-more')),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('correction-load-more')), findsOneWidget);

    oldLoadMore.complete(
      _jsonResponse(
        _history(
          corrections: _correctionPage(21, 20),
          latest: _latestCorrection(40),
          offset: 20,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('correction-load-more')));
    await tester.pumpAndSettle();
    expect(find.text('Loading...'), findsNothing);
  });

  testWidgets('rapid duplicate Create taps open only one correction route', (
    tester,
  ) async {
    var lifecycleGets = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        lifecycleGets += 1;
        return _jsonResponse(_cropCycle());
      }
      return _jsonResponse(_history());
    });
    await _pumpHistory(tester, fixture);
    await tester.pumpAndSettle();
    final create = find.byKey(const Key('create-correction-button'));
    await tester.tap(create);
    await tester.tap(create, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.byType(AddCropObservationCorrectionScreen), findsOneWidget);
    expect(lifecycleGets, 2);
  });

  testWidgets('unresolved inspection survives closing and reopening history', (
    tester,
  ) async {
    var historyGets = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      historyGets += 1;
      return historyGets == 1
          ? http.Response('{}', 500)
          : _jsonResponse(_history());
    });
    await tester.pumpWidget(
      MaterialApp(
        home: _HistoryHost(fixture: fixture, initialIntent: _uncertainIntent()),
      ),
    );
    await tester.tap(find.text('Open history'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('correction-history-back')));
    await tester.pumpAndSettle();
    expect(find.text('Inspection pending: true'), findsOneWidget);

    await tester.tap(find.text('Open history'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('cannot prove whether the earlier idempotency key'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('create-correction-button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('correction-history-back')));
    await tester.pumpAndSettle();
    expect(find.text('Inspection pending: false'), findsOneWidget);
  });

  testWidgets('pending authoritative Refresh cannot permit mutation', (
    tester,
  ) async {
    final refresh = Completer<http.Response>();
    var historyGets = 0;
    final fixture = await _fixture((request) async {
      if (request.url.path == '/api/v1/crops/7') {
        return _jsonResponse(_cropCycle());
      }
      historyGets += 1;
      return historyGets == 1 ? _jsonResponse(_history()) : refresh.future;
    });
    await _pumpHistory(tester, fixture);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('create-correction-button')), findsOneWidget);
    tester
        .widget<IconButton>(find.byKey(const Key('correction-history-refresh')))
        .onPressed!();
    await tester.pump();
    expect(historyGets, 2);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('create-correction-button')), findsNothing);

    refresh.complete(_jsonResponse(_history()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('create-correction-button')), findsOneWidget);
  });
}

Future<void> _pumpFormHost(
  WidgetTester tester,
  _Fixture fixture, {
  CorrectionUuidGenerator uuidGenerator = generateSecureCorrectionUuid,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: _FormHost(fixture: fixture, uuidGenerator: uuidGenerator),
    ),
  );
}

Future<void> _submitForm(WidgetTester tester, {required String reason}) async {
  await tester.enterText(
    find.byKey(const Key('correction-reason-field')),
    reason,
  );
  await tester.drag(
    find.byKey(const Key('correction-form')),
    const Offset(0, -1100),
  );
  await tester.pumpAndSettle();
  tester
      .widget<FilledButton>(find.byKey(const Key('save-correction-button')))
      .onPressed!();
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

class _FormHost extends StatefulWidget {
  const _FormHost({required this.fixture, required this.uuidGenerator});

  final _Fixture fixture;
  final CorrectionUuidGenerator uuidGenerator;

  @override
  State<_FormHost> createState() => _FormHostState();
}

class _FormHostState extends State<_FormHost> {
  AddCropObservationCorrectionOutcome? _outcome;

  Future<void> _open() async {
    final result = await Navigator.of(context)
        .push<AddCropObservationCorrectionResult>(
          MaterialPageRoute(
            builder: (_) => AddCropObservationCorrectionScreen(
              cropCycleId: 7,
              observationId: 18,
              cropLabel: 'Rice (Crop Cycle #7)',
              history: _historyModel(),
              correctionService: widget.fixture.corrections,
              archiveService: widget.fixture.archive,
              session: widget.fixture.session,
              uuidGenerator: widget.uuidGenerator,
            ),
          ),
        );
    if (mounted && result != null) setState(() => _outcome = result.outcome);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton(onPressed: _open, child: const Text('Open form')),
          if (_outcome != null) Text('Result: ${_outcome!.name}'),
        ],
      ),
    ),
  );
}

class _HistoryHost extends StatefulWidget {
  const _HistoryHost({required this.fixture, required this.initialIntent});

  final _Fixture fixture;
  final CropObservationCorrectionIntent initialIntent;

  @override
  State<_HistoryHost> createState() => _HistoryHostState();
}

class _HistoryHostState extends State<_HistoryHost> {
  CropObservationCorrectionIntent? _pending;

  @override
  void initState() {
    super.initState();
    _pending = widget.initialIntent;
  }

  Future<void> _open() async {
    final result = await Navigator.of(context)
        .push<CropObservationCorrectionHistoryResult>(
          MaterialPageRoute(
            builder: (_) => CropObservationCorrectionHistoryScreen(
              cropCycleId: 7,
              observationId: 18,
              cropLabel: 'Rice (Crop Cycle #7)',
              correctionService: widget.fixture.corrections,
              archiveService: widget.fixture.archive,
              session: widget.fixture.session,
              initialUncertainIntent: _pending,
            ),
          ),
        );
    if (mounted && result != null) {
      setState(() => _pending = result.unresolvedIntent);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton(onPressed: _open, child: const Text('Open history')),
          Text('Inspection pending: ${_pending != null}'),
        ],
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

CropObservationCorrectionIntent _uncertainIntent() =>
    CropObservationCorrectionIntent.withIdempotencyKey(
      cropCycleId: 7,
      observationId: 18,
      request: CropObservationCorrectionCreate(
        supersedesCorrectionId: null,
        observationDate: DateTime.utc(2026, 11, 20),
        category: CropObservationCategory.general,
        notes: 'Original note',
        reason: 'Uncertain correction',
      ),
      idempotencyKey: _uuid,
    );

Map<String, dynamic> _history({
  List<Object?> corrections = const [],
  Map<String, dynamic>? latest,
  int limit = 20,
  int offset = 0,
}) => {
  'original': _original(),
  'corrections': corrections,
  'latest': latest ?? _latestOriginal(),
  'limit': limit,
  'offset': offset,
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
  int? predecessor,
  String date = '2026-11-30',
  String category = 'general',
  String notes = 'Corrected note',
  String reason = 'Wrong date',
}) => {
  'id': id,
  'observation_id': 18,
  'supersedes_correction_id': predecessor,
  'observation_date': date,
  'category': category,
  'notes': notes,
  'reason': reason,
  'created_at': '2026-11-30T11:00:00Z',
};

List<Map<String, dynamic>> _correctionPage(int start, int count) =>
    List.generate(count, (index) {
      final id = start + index;
      return _correction(
        id,
        predecessor: id == 1 ? null : id - 1,
        category: 'growth',
        notes: 'Correction $id',
        reason: 'Reason $id',
      );
    });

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
