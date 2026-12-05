import 'package:agrocrew/features/crops/data/models/crop_observation.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation_correction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CropObservationCorrection', () {
    test('parses first and subsequent corrections', () {
      final first = CropObservationCorrection.fromJson(_correctionJson(31));
      final next = CropObservationCorrection.fromJson(
        _correctionJson(32, predecessor: 31),
      );
      expect(first.supersedesCorrectionId, isNull);
      expect(next.supersedesCorrectionId, 31);
      expect(first.createdAt, DateTime.utc(2026, 11, 30, 11));
    });

    test('accepts all six controlled categories', () {
      for (final category in CropObservationCategory.values) {
        final json = _correctionJson(31)..['category'] = category.wireValue;
        expect(CropObservationCorrection.fromJson(json).category, category);
      }
    });

    test('rejects non-positive, string, boolean, and missing IDs', () {
      for (final value in [0, -1, '31', true]) {
        final json = _correctionJson(31)..['id'] = value;
        expect(
          () => CropObservationCorrection.fromJson(json),
          throwsFormatException,
        );
      }
      final missing = _correctionJson(31)..remove('observation_id');
      expect(
        () => CropObservationCorrection.fromJson(missing),
        throwsFormatException,
      );
    });

    test('rejects invalid predecessor and unknown or extra fields', () {
      for (final value in [0, -1, '1', false]) {
        final json = _correctionJson(31)..['supersedes_correction_id'] = value;
        expect(
          () => CropObservationCorrection.fromJson(json),
          throwsFormatException,
        );
      }
      final unknown = _correctionJson(31)..['category'] = 'diagnosis';
      final extra = _correctionJson(31)
        ..['updated_at'] = '2026-11-30T11:00:00Z';
      expect(
        () => CropObservationCorrection.fromJson(unknown),
        throwsFormatException,
      );
      expect(
        () => CropObservationCorrection.fromJson(extra),
        throwsFormatException,
      );
    });

    test('validates Unicode text by code points at boundaries', () {
      final valid = _correctionJson(31)
        ..['notes'] = '\u{1F331}' * 10000
        ..['reason'] = '\u00E9' * 2000;
      expect(
        CropObservationCorrection.fromJson(valid).notes.runes.length,
        10000,
      );
      for (final entry in [
        ('notes', '\u{1F331}' * 10001),
        ('reason', '\u00E9' * 2001),
        ('notes', '  '),
        ('reason', '\t'),
      ]) {
        final json = _correctionJson(31)..[entry.$1] = entry.$2;
        expect(
          () => CropObservationCorrection.fromJson(json),
          throwsFormatException,
        );
      }
    });

    test('enforces exact ASCII calendar dates and real leap dates', () {
      for (final value in [
        '2026-W48-5',
        '2026-334',
        '20261130',
        '2026-1-02',
        '2026-11-30T00:00:00Z',
        '\uFF12\uFF10\uFF12\uFF16-\uFF11\uFF11-\uFF13\uFF10',
        '2026-02-29',
      ]) {
        final json = _correctionJson(31)..['observation_date'] = value;
        expect(
          () => CropObservationCorrection.fromJson(json),
          throwsFormatException,
        );
      }
      for (final value in ['2024-02-29', '2099-12-31']) {
        final json = _correctionJson(31)..['observation_date'] = value;
        expect(
          CropObservationCorrection.fromJson(json).observationDate.day,
          greaterThan(0),
        );
      }
    });

    test('normalizes UTC, offset, fractional, and naive timestamps', () {
      final values = {
        '2026-11-30T11:00:00Z': DateTime.utc(2026, 11, 30, 11),
        '2026-11-30T16:30:00+05:30': DateTime.utc(2026, 11, 30, 11),
        '2026-11-30T11:00:00.123456Z': DateTime.utc(
          2026,
          11,
          30,
          11,
          0,
          0,
          123,
          456,
        ),
        '2026-11-30T11:00:00': DateTime.utc(2026, 11, 30, 11),
      };
      for (final entry in values.entries) {
        final json = _correctionJson(31)..['created_at'] = entry.key;
        expect(CropObservationCorrection.fromJson(json).createdAt, entry.value);
      }
      final malformed = _correctionJson(31)..['created_at'] = 'yesterday';
      expect(
        () => CropObservationCorrection.fromJson(malformed),
        throwsFormatException,
      );
    });
  });

  group('create request and intent', () {
    test('serializes exactly five fields including explicit null', () {
      final json = _create().toJson();
      expect(json, {
        'supersedes_correction_id': null,
        'observation_date': '2026-11-30',
        'category': 'growth',
        'notes': 'Corrected \u{1F331} note',
        'reason': 'Wrong date',
      });
      expect(json, isNot(contains('idempotency_key')));
      expect(json, isNot(contains('crop_cycle_id')));
      expect(json, isNot(contains('observation_id')));
    });

    test(
      'trims edges, preserves internal whitespace, and does not shift dates',
      () {
        final request = CropObservationCorrectionCreate(
          supersedesCorrectionId: 31,
          observationDate: DateTime(2026, 11, 30, 23, 59),
          category: CropObservationCategory.soil,
          notes: '  two  spaces  ',
          reason: '  because  details  ',
        );
        expect(
          request.toJson(),
          containsPair('observation_date', '2026-11-30'),
        );
        expect(request.toJson(), containsPair('notes', 'two  spaces'));
        expect(request.toJson(), containsPair('reason', 'because  details'));
      },
    );

    test('rejects invalid predecessor and text without truncating', () {
      expect(() => _create(predecessor: 0).toJson(), throwsFormatException);
      expect(() => _create(notes: ' ').toJson(), throwsFormatException);
      expect(() => _create(reason: 'x' * 2001).toJson(), throwsFormatException);
    });

    test('generates a UUID once and snapshots normalized payload', () {
      var calls = 0;
      final intent = CropObservationCorrectionIntent.create(
        cropCycleId: 7,
        observationId: 18,
        request: _create(notes: '  saved note  '),
        uuidGenerator: () {
          calls += 1;
          return '11111111-2222-4333-8444-555555555555';
        },
      );
      expect(calls, 1);
      expect(intent.idempotencyKey, '11111111-2222-4333-8444-555555555555');
      expect(intent.request.notes, 'saved note');
      expect(intent.request.toJson(), intent.request.toJson());
    });

    test('different intents receive different injected keys', () {
      var next = 0;
      String generator() => next++ == 0
          ? '11111111-2222-4333-8444-555555555555'
          : 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
      final first = CropObservationCorrectionIntent.create(
        cropCycleId: 7,
        observationId: 18,
        request: _create(),
        uuidGenerator: generator,
      );
      final second = CropObservationCorrectionIntent.create(
        cropCycleId: 7,
        observationId: 18,
        request: _create(notes: 'Different'),
        uuidGenerator: generator,
      );
      expect(first.idempotencyKey, isNot(second.idempotencyKey));
      expect(
        () => CropObservationCorrectionIntent.withIdempotencyKey(
          cropCycleId: 7,
          observationId: 18,
          request: _create(),
          idempotencyKey: 'not-a-uuid',
        ),
        throwsFormatException,
      );
    });

    test('default generator creates distinct RFC 4122 UUID-v4 values', () {
      final values = List.generate(32, (_) => generateSecureCorrectionUuid());
      final pattern = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      expect(values.every(pattern.hasMatch), isTrue);
      expect(values.toSet(), hasLength(values.length));
    });
  });

  group('history', () {
    test('parses empty history with original as latest', () {
      final history = _parseHistory(_historyJson());
      expect(history.corrections, isEmpty);
      expect(history.latest.source, CropObservationLatestSource.original);
      expect(history.latest.correctionId, isNull);
      expect(
        () => history.corrections.add(
          CropObservationCorrection.fromJson(_correctionJson(31)),
        ),
        throwsUnsupportedError,
      );
    });

    test('preserves logical page order and accepts latest outside page', () {
      final json = _historyJson(
        corrections: [
          _correctionJson(32, predecessor: 31),
          _correctionJson(33, predecessor: 32),
        ],
        latest: _latestCorrectionJson(99),
        limit: 2,
        offset: 1,
      );
      final history = _parseHistory(json, limit: 2, offset: 1);
      expect(history.corrections.map((item) => item.id), [32, 33]);
      expect(history.latest.correctionId, 99);
    });

    test('rejects a nonempty page when original is reported latest', () {
      expect(
        () => _parseHistory(_historyJson(corrections: [_correctionJson(31)])),
        throwsFormatException,
      );
    });

    test('does not require omitted predecessors on a partial page', () {
      final history = _parseHistory(
        _historyJson(
          corrections: [_correctionJson(40, predecessor: 39)],
          latest: _latestCorrectionJson(40),
          limit: 1,
          offset: 39,
        ),
        limit: 1,
        offset: 39,
      );
      expect(history.corrections.single.supersedesCorrectionId, 39);
    });

    test(
      'rejects source/identity, parent, duplicate, and pagination errors',
      () {
        final cases = <Map<String, dynamic>>[
          _historyJson()
            ..['latest'] = (_latestOriginalJson()..['source'] = 'unknown'),
          _historyJson()
            ..['latest'] = (_latestOriginalJson()..['correction_id'] = 31),
          _historyJson()
            ..['original'] = (_observationJson()..['crop_cycle_id'] = 8),
          _historyJson(corrections: [_correctionJson(31), _correctionJson(31)]),
          _historyJson()..['limit'] = 0,
          _historyJson()..['offset'] = -1,
        ];
        for (final value in cases) {
          expect(() => _parseHistory(value), throwsFormatException);
        }
      },
    );

    test('rejects mixed invalid entries and wrong latest snapshot', () {
      final mixed = _historyJson(
        corrections: [
          _correctionJson(31),
          {'id': 32},
        ],
      );
      final mismatch = _historyJson(
        corrections: [_correctionJson(31)],
        latest: _latestCorrectionJson(31)..['notes'] = 'Mismatch',
      );
      expect(() => _parseHistory(mixed), throwsFormatException);
      expect(() => _parseHistory(mismatch), throwsFormatException);
    });
  });
}

CropObservationCorrectionCreate _create({
  int? predecessor,
  String notes = '  Corrected \u{1F331} note  ',
  String reason = '  Wrong date  ',
}) => CropObservationCorrectionCreate(
  supersedesCorrectionId: predecessor,
  observationDate: DateTime.utc(2026, 11, 30),
  category: CropObservationCategory.growth,
  notes: notes,
  reason: reason,
);

CropObservationCorrectionHistory _parseHistory(
  Map<String, dynamic> json, {
  int limit = 100,
  int offset = 0,
}) => CropObservationCorrectionHistory.fromJson(
  json,
  expectedCropCycleId: 7,
  expectedObservationId: 18,
  expectedLimit: limit,
  expectedOffset: offset,
);

Map<String, dynamic> _correctionJson(int id, {int? predecessor}) => {
  'id': id,
  'observation_id': 18,
  'supersedes_correction_id': predecessor,
  'observation_date': '2026-11-30',
  'category': 'growth',
  'notes': 'Corrected note',
  'reason': 'Wrong date',
  'created_at': '2026-11-30T11:00:00Z',
};

Map<String, dynamic> _observationJson() => {
  'id': 18,
  'crop_cycle_id': 7,
  'observation_date': '2026-11-20',
  'category': 'general',
  'notes': 'Original note',
  'created_at': '2026-11-20T10:00:00Z',
  'updated_at': '2026-11-20T10:00:00Z',
};

Map<String, dynamic> _latestOriginalJson() => {
  'source': 'original',
  'observation_id': 18,
  'correction_id': null,
  'crop_cycle_id': 7,
  'observation_date': '2026-11-20',
  'category': 'general',
  'notes': 'Original note',
  'created_at': '2026-11-20T10:00:00Z',
};

Map<String, dynamic> _latestCorrectionJson(int id) => {
  'source': 'correction',
  'observation_id': 18,
  'correction_id': id,
  'crop_cycle_id': 7,
  'observation_date': '2026-11-30',
  'category': 'growth',
  'notes': 'Corrected note',
  'created_at': '2026-11-30T11:00:00Z',
};

Map<String, dynamic> _historyJson({
  List<Object?> corrections = const [],
  Map<String, dynamic>? latest,
  int limit = 100,
  int offset = 0,
}) => {
  'original': _observationJson(),
  'corrections': corrections,
  'latest': latest ?? _latestOriginalJson(),
  'limit': limit,
  'offset': offset,
};
