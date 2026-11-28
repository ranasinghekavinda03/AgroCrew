import 'package:agrocrew/features/crops/data/models/crop_observation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CropObservation response parsing', () {
    test('parses a complete response without shifting calendar date', () {
      final observation = CropObservation.fromJson(_observationJson());

      expect(observation.id, 41);
      expect(observation.cropCycleId, 12);
      expect(observation.observationDate, DateTime.utc(2026, 11, 27));
      expect(observation.category, CropObservationCategory.irrigation);
      expect(observation.notes, 'Topsoil was dry before irrigation. 🌱');
      expect(
        observation.createdAt,
        DateTime.utc(2026, 11, 27, 14, 20, 10, 123, 456),
      );
      expect(observation.updatedAt, observation.createdAt);
    });

    for (final category in CropObservationCategory.values) {
      test('accepts category ${category.wireValue}', () {
        final observation = CropObservation.fromJson(
          _observationJson(category: category.wireValue),
        );
        expect(observation.category, category);
      });
    }

    test('rejects unknown categories explicitly', () {
      expect(
        () => CropObservation.fromJson(_observationJson(category: 'disease')),
        throwsFormatException,
      );
    });

    for (final field in _observationJson().keys) {
      test('requires response field $field', () {
        final value = _observationJson()..remove(field);
        expect(() => CropObservation.fromJson(value), throwsFormatException);
      });
    }

    test('requires a JSON object', () {
      for (final value in <Object?>[null, [], 'observation', 41]) {
        expect(() => CropObservation.fromJson(value), throwsFormatException);
      }
    });

    test('requires positive integer IDs without coercion', () {
      for (final field in ['id', 'crop_cycle_id']) {
        for (final value in <Object?>[0, -1, 1.5, '1', null, true]) {
          final json = _observationJson()..[field] = value;
          expect(() => CropObservation.fromJson(json), throwsFormatException);
        }
      }
    });

    test('requires nonblank bounded string notes and preserves Unicode', () {
      for (final value in <Object?>[null, 1, '', ' \t\n ']) {
        final json = _observationJson()..['notes'] = value;
        expect(() => CropObservation.fromJson(json), throwsFormatException);
      }
      final unicode = CropObservation.fromJson(
        _observationJson()..['notes'] = 'පැළ හොඳින් වැඩෙයි 🌱',
      );
      expect(unicode.notes, 'පැළ හොඳින් වැඩෙයි 🌱');
      expect(
        () => CropObservation.fromJson(
          _observationJson()..['notes'] = '🌱' * 10001,
        ),
        throwsFormatException,
      );
    });

    test('accepts leap dates, year boundaries, and future dates', () {
      for (final entry in <String, DateTime>{
        '0001-01-01': DateTime.utc(1, 1, 1),
        '2024-02-29': DateTime.utc(2024, 2, 29),
        '2099-12-31': DateTime.utc(2099, 12, 31),
        '9999-12-31': DateTime.utc(9999, 12, 31),
      }.entries) {
        final observation = CropObservation.fromJson(
          _observationJson()..['observation_date'] = entry.key,
        );
        expect(observation.observationDate, entry.value);
      }
    });

    for (final value in [
      '2026-W48-5',
      '2025-W01-1',
      '20261127',
      '2026-327',
      '2026-1-01',
      '2026-11-7',
      '2026-02-30',
      '2023-02-29',
      '2026-11-27T00:00:00',
      '2026-11-27T00:00:00Z',
      '２０２６-１１-２７',
      '٢٠٢٦-١١-٢٧',
    ]) {
      test('rejects non-calendar date form $value', () {
        expect(
          () => CropObservation.fromJson(
            _observationJson()..['observation_date'] = value,
          ),
          throwsFormatException,
        );
      });
    }

    test('rejects non-string observation dates', () {
      for (final value in <Object?>[null, 20261127, true]) {
        expect(
          () => CropObservation.fromJson(
            _observationJson()..['observation_date'] = value,
          ),
          throwsFormatException,
        );
      }
    });

    test('parses UTC, offsets, fractional seconds, and SQLite-naive UTC', () {
      final utc = CropObservation.fromJson(
        _observationJson()..['created_at'] = '2026-11-27T14:20:10Z',
      );
      expect(utc.createdAt, DateTime.utc(2026, 11, 27, 14, 20, 10));

      final offset = CropObservation.fromJson(
        _observationJson()..['created_at'] = '2026-11-27T14:20:10.123456+05:30',
      );
      expect(offset.createdAt, DateTime.utc(2026, 11, 27, 8, 50, 10, 123, 456));

      final naive = CropObservation.fromJson(
        _observationJson()..['created_at'] = '2026-11-27T14:20:10.5',
      );
      expect(naive.createdAt, DateTime.utc(2026, 11, 27, 14, 20, 10, 500));
    });

    test('rejects malformed or non-string timestamps', () {
      for (final field in ['created_at', 'updated_at']) {
        for (final value in <Object?>[
          null,
          1,
          '2026-11-27',
          '2026-11-27 14:20:10Z',
          '2026-02-30T14:20:10Z',
          '2026-11-27T24:00:00Z',
          '2026-11-27T14:20:10+24:00',
          '2026-11-27T14:20:10.1234567Z',
          '２０２６-１１-２７T14:20:10Z',
        ]) {
          final json = _observationJson()..[field] = value;
          expect(() => CropObservation.fromJson(json), throwsFormatException);
        }
      }
    });
  });

  group('CropObservationCreate serialization', () {
    test('emits exactly the three allowed fields with trimmed notes', () {
      final payload = CropObservationCreate(
        observationDate: DateTime.utc(2026, 11, 27),
        category: CropObservationCategory.growth,
        notes: '  New leaves appeared. 🌱  ',
      ).toJson();

      expect(payload, {
        'observation_date': '2026-11-27',
        'category': 'growth',
        'notes': 'New leaves appeared. 🌱',
      });
      expect(payload.keys, hasLength(3));
      for (final forbidden in [
        'id',
        'crop_cycle_id',
        'farm_id',
        'user_id',
        'created_at',
        'updated_at',
      ]) {
        expect(payload, isNot(contains(forbidden)));
      }
    });

    test('serializes every stable category wire value', () {
      for (final category in CropObservationCategory.values) {
        final payload = _create(category: category).toJson();
        expect(payload['category'], category.wireValue);
      }
    });

    test('preserves meaningful internal whitespace', () {
      expect(
        _create(notes: '  first\n  second  ').toJson()['notes'],
        'first\n  second',
      );
    });

    test('uses Unicode code points for the 10,000 limit', () {
      final accepted = _create(notes: '🌱' * 10000).toJson();
      expect((accepted['notes'] as String).runes.length, 10000);
      expect(
        () => _create(notes: '🌱' * 10001).toJson(),
        throwsFormatException,
      );
    });

    test('rejects empty and whitespace-only notes', () {
      for (final notes in ['', ' ', '\t\r\n']) {
        expect(() => _create(notes: notes).toJson(), throwsFormatException);
      }
    });

    test('permits future dates and does not apply timezone conversion', () {
      expect(
        _create(date: DateTime(2099, 12, 31, 23, 59))
            .toJson()['observation_date'],
        '2099-12-31',
      );
      expect(
        _create(date: DateTime.utc(2026, 1, 2, 0, 1))
            .toJson()['observation_date'],
        '2026-01-02',
      );
    });

    test('accepts leap dates and rejects unsupported years', () {
      expect(
        _create(date: DateTime.utc(2024, 2, 29)).toJson()['observation_date'],
        '2024-02-29',
      );
      expect(
        () => _create(date: DateTime.utc(10000, 1, 1)).toJson(),
        throwsFormatException,
      );
    });
  });
}

Map<String, Object?> _observationJson({
  int id = 41,
  int cropCycleId = 12,
  String category = 'irrigation',
}) => {
  'id': id,
  'crop_cycle_id': cropCycleId,
  'observation_date': '2026-11-27',
  'category': category,
  'notes': 'Topsoil was dry before irrigation. 🌱',
  'created_at': '2026-11-27T14:20:10.123456Z',
  'updated_at': '2026-11-27T14:20:10.123456Z',
};

CropObservationCreate _create({
  DateTime? date,
  CropObservationCategory category = CropObservationCategory.general,
  String notes = 'Note',
}) => CropObservationCreate(
  observationDate: date ?? DateTime.utc(2026, 11, 27),
  category: category,
  notes: notes,
);
