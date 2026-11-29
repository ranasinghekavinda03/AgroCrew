import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/features/crops/presentation/add_crop_observation_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'observation_ui_test_support.dart';

void main() {
  testWidgets('parent is read-only and cancel dispatches no POST', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      return http.Response('{}', 500);
    });
    await _pump(tester, fixture);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
    expect(
      find.byKey(const Key('observation-parent-read-only')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('cancel-add-observation-button')));
    await tester.pumpAndSettle();
    expect(calls, 0);
  });

  testWidgets('valid future date sends exact body once and typed result', (
    tester,
  ) async {
    var posts = 0;
    Map<String, dynamic>? body;
    final fixture = await observationUiFixture((request) async {
      posts += 1;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/crops/12/observations');
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return jsonHttpResponse(
        observationJson(
          41,
          date: '2099-12-31',
          category: 'pest_or_disease_symptom',
          notes: 'Line one\n  தமிழ் 🌱 line two',
        ),
        status: 201,
      );
    });
    final hostKey = GlobalKey<_ResultHostState>();
    await tester.pumpWidget(
      MaterialApp(
        home: _ResultHost(key: hostKey, fixture: fixture),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _fill(
      tester,
      date: '2099-12-31',
      category: 'Pest or Disease Symptoms',
      notes: '  Line one\n  தமிழ் 🌱 line two  ',
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(body, {
      'observation_date': '2099-12-31',
      'category': 'pest_or_disease_symptom',
      'notes': 'Line one\n  தமிழ் 🌱 line two',
    });
    expect(
      hostKey.currentState!.result!.outcome,
      AddCropObservationOutcome.confirmed,
    );
    expect(hostKey.currentState!.result!.observation!.id, 41);
  });

  testWidgets('blank and 10001 code point notes reject without dispatch', (
    tester,
  ) async {
    var posts = 0;
    final fixture = await observationUiFixture((_) async {
      posts += 1;
      return http.Response('{}', 500);
    });
    await _pump(tester, fixture);
    await _fill(tester, date: '2026-11-29', category: 'General', notes: '   ');
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    expect(find.text('Enter observation notes.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('observation-notes-field')),
      '🌱' * 10001,
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    expect(find.textContaining('10,000'), findsWidgets);
    expect(posts, 0);
  });

  testWidgets('10000 Unicode code points are accepted', (tester) async {
    var posts = 0;
    final fixture = await observationUiFixture((request) async {
      posts += 1;
      final notes =
          (jsonDecode(request.body) as Map<String, dynamic>)['notes'] as String;
      expect(notes.runes.length, 10000);
      return jsonHttpResponse(
        observationJson(1, category: 'soil', notes: notes),
        status: 201,
      );
    });
    await _pump(tester, fixture);
    await _fill(
      tester,
      date: '2026-11-29',
      category: 'Soil',
      notes: '🌱' * 10000,
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pumpAndSettle();
    expect(posts, 1);
  });

  for (final status in [401, 404, 422]) {
    testWidgets('HTTP $status is definite and does not replay', (tester) async {
      var posts = 0;
      final fixture = await observationUiFixture((_) async {
        posts += 1;
        return http.Response('{}', status);
      });
      await _pump(tester, fixture);
      await _fill(tester, date: '2026-11-29', category: 'Other', notes: 'Note');
      await tester.tap(find.byKey(const Key('save-observation-button')));
      await tester.pumpAndSettle();
      expect(posts, 1);
      if (status == 401) {
        expect(find.byKey(const Key('inspect-observations-button')), findsNothing);
      } else {
        expect(
          find.byKey(const Key('inspect-observations-button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('save-observation-button')),
          findsOneWidget,
        );
      }
    });
  }

  for (final scenario in ['network', 'timeout', '500', 'bad-201']) {
    testWidgets('$scenario is uncertain, one-shot, and returns typed result', (
      tester,
    ) async {
      var posts = 0;
      final fixture = await observationUiFixture((_) {
        posts += 1;
        return switch (scenario) {
          'network' => Future<http.Response>.error(
            http.ClientException('private'),
          ),
          'timeout' => Completer<http.Response>().future,
          '500' => Future.value(http.Response('{}', 500)),
          _ => Future.value(http.Response('{bad', 201)),
        };
      }, timeout: const Duration(milliseconds: 20));
      final hostKey = GlobalKey<_ResultHostState>();
      await tester.pumpWidget(
        MaterialApp(
          home: _ResultHost(key: hostKey, fixture: fixture),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await _fill(
        tester,
        date: '2026-11-29',
        category: 'Growth',
        notes: 'Note',
      );
      await tester.tap(find.byKey(const Key('save-observation-button')));
        if (scenario == 'timeout') {
        await tester.pump(const Duration(milliseconds: 30));
        }
      await tester.pumpAndSettle();
      expect(posts, 1);
      expect(find.textContaining('may have been saved'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(find.byKey(const Key('save-observation-button')), findsNothing);
      final inspect = find.byKey(const Key('inspect-observations-button'));
      tester.widget<FilledButton>(inspect).onPressed!();
      await tester.pumpAndSettle();
      expect(
        hostKey.currentState!.result!.outcome,
        AddCropObservationOutcome.uncertain,
      );
      expect(posts, 1);
    });
  }

  testWidgets('pending POST disables save and cancel and blocks back', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    var posts = 0;
    final fixture = await observationUiFixture((_) {
      posts += 1;
      return pending.future;
    });
    await _pump(tester, fixture);
    await _fill(
      tester,
      date: '2026-11-29',
      category: 'Irrigation',
      notes: 'Watered',
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    expect(posts, 1);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('save-observation-button')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const Key('cancel-add-observation-button')),
          )
          .onPressed,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(AddCropObservationScreen), findsOneWidget);
    pending.complete(
      jsonHttpResponse(
        observationJson(2, category: 'irrigation', notes: 'Watered'),
        status: 201,
      ),
    );
    await tester.pumpAndSettle();
    expect(posts, 1);
  });

  testWidgets('account replacement during POST closes and ignores success', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await tester.pumpWidget(
      MaterialApp(home: _ResultHost(fixture: fixture)),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _fill(
      tester,
      date: '2026-11-29',
      category: 'General',
      notes: 'Old account note',
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    await replaceObservationUiAccount(fixture);
    await tester.pumpAndSettle();
    expect(find.byType(AddCropObservationScreen), findsNothing);
    pending.complete(
      jsonHttpResponse(
        observationJson(9, category: 'general', notes: 'Old account note'),
        status: 201,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final config in [
    (const Size(320, 700), 1.0),
    (const Size(1500, 1000), 1.8),
  ]) {
    testWidgets('form fits ${config.$1} scale ${config.$2}', (tester) async {
      final fixture = await observationUiFixture(
        (_) async => http.Response('{}', 500),
      );
      await _pump(tester, fixture, size: config.$1, textScale: config.$2);
      expect(find.byKey(const Key('add-observation-form')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _fill(
  WidgetTester tester, {
  required String date,
  required String category,
  required String notes,
}) async {
  await tester.enterText(find.byKey(const Key('observation-date-field')), date);
  await tester.tap(find.byKey(const Key('observation-category-field')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(category).last);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('observation-notes-field')),
    notes,
  );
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
      home: AddCropObservationScreen(
        cropCycleId: 12,
        cropLabel: 'Tomato (Crop Cycle #12)',
        observationService: fixture.service,
        session: fixture.session,
      ),
    ),
  );
}

class _ResultHost extends StatefulWidget {
  const _ResultHost({super.key, required this.fixture});
  final ObservationUiFixture fixture;
  @override
  State<_ResultHost> createState() => _ResultHostState();
}

class _ResultHostState extends State<_ResultHost> {
  AddCropObservationResult? result;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () async {
        final value = await Navigator.of(context)
            .push<AddCropObservationResult>(
              MaterialPageRoute(
                builder: (_) => AddCropObservationScreen(
                  cropCycleId: 12,
                  cropLabel: 'Tomato (Crop Cycle #12)',
                  observationService: widget.fixture.service,
                  session: widget.fixture.session,
                ),
              ),
            );
        if (mounted) setState(() => result = value);
      },
      child: const Text('Open'),
    ),
  );
}
