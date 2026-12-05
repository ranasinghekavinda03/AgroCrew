import 'package:agrocrew/features/crops/data/models/crop_cycle.dart';
import 'package:agrocrew/features/crops/data/models/crop_cycle_archive.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CropCycleArchiveSnapshot', () {
    test('parses valid unarchived version-1 snapshot', () {
      final snapshot = CropCycleArchiveSnapshot.fromJson(_json());
      expect(snapshot.cropCycleId, 7);
      expect(snapshot.version, 1);
      expect(snapshot.archivedAt, isNull);
      expect(snapshot.isArchived, isFalse);
    });

    test('parses archived UTC, offset, fractional, and naive timestamps', () {
      final cases = {
        '2026-12-02T10:30:00Z': DateTime.utc(2026, 12, 2, 10, 30),
        '2026-12-02T16:00:00+05:30': DateTime.utc(2026, 12, 2, 10, 30),
        '2026-12-02T10:30:00.123456Z': DateTime.utc(
          2026,
          12,
          2,
          10,
          30,
          0,
          123,
          456,
        ),
        '2026-12-02T10:30:00': DateTime.utc(2026, 12, 2, 10, 30),
      };
      for (final entry in cases.entries) {
        final snapshot = CropCycleArchiveSnapshot.fromJson(
          _json(archivedAt: entry.key, version: 2),
        );
        expect(snapshot.archivedAt, entry.value);
        expect(snapshot.isArchived, isTrue);
      }
    });

    test('requires archived_at and a strict positive version', () {
      final missingArchive = _json()..remove('archived_at');
      final missingVersion = _json()..remove('version');
      for (final value in [missingArchive, missingVersion]) {
        expect(
          () => CropCycleArchiveSnapshot.fromJson(value),
          throwsFormatException,
        );
      }
      for (final version in [0, -1, '1', true, 1.5]) {
        expect(
          () => CropCycleArchiveSnapshot.fromJson(_json(version: version)),
          throwsFormatException,
        );
      }
    });

    test(
      'rejects malformed timestamps and invalid identity/required fields',
      () {
        for (final timestamp in ['yesterday', '2026-02-30T10:00:00Z', 7]) {
          expect(
            () => CropCycleArchiveSnapshot.fromJson(
              _json(archivedAt: timestamp, version: 2),
            ),
            throwsFormatException,
          );
        }
        for (final id in [0, -1, '7', true]) {
          final value = _json()..['id'] = id;
          expect(
            () => CropCycleArchiveSnapshot.fromJson(value),
            throwsFormatException,
          );
        }
        final missing = _json()..remove('crop_type');
        final wrong = _json()..['farm_id'] = '3';
        expect(
          () => CropCycleArchiveSnapshot.fromJson(missing),
          throwsFormatException,
        );
        expect(
          () => CropCycleArchiveSnapshot.fromJson(wrong),
          throwsFormatException,
        );
      },
    );

    test('preserves all four existing CropCycle statuses', () {
      for (final status in CropStatus.values) {
        final value = _json()..['status'] = status.wireValue;
        expect(
          CropCycleArchiveSnapshot.fromJson(value).cropCycle.status,
          status,
        );
      }
    });
  });

  group('CropCycleArchiveIntent', () {
    test('archive transition snapshots identity/version without mutation', () {
      final snapshot = CropCycleArchiveSnapshot.fromJson(_json(version: 4));
      final intent = CropCycleArchiveIntent.archive(snapshot);
      expect(intent.cropCycleId, 7);
      expect(intent.expectedVersion, 4);
      expect(intent.action, CropCycleArchiveAction.archive);
      expect(intent.wasArchived, isFalse);
      expect(intent.requestedArchivedState, isTrue);
      expect(intent.isStateTransition, isTrue);
      expect(intent.expectedResponseVersion, 5);
      expect(snapshot.version, 4);
    });

    test('restore transition is distinct from archive intent', () {
      final snapshot = CropCycleArchiveSnapshot.fromJson(
        _json(version: 2, archivedAt: '2026-12-02T10:30:00Z'),
      );
      final archive = CropCycleArchiveIntent.archive(snapshot);
      final restore = CropCycleArchiveIntent.restore(snapshot);
      expect(archive.action, CropCycleArchiveAction.archive);
      expect(archive.isStateTransition, isFalse);
      expect(archive.expectedResponseVersion, 2);
      expect(restore.action, CropCycleArchiveAction.restore);
      expect(restore.isStateTransition, isTrue);
      expect(restore.expectedResponseVersion, 3);
      expect(restore.expectedVersion, 2);
    });

    test('current-state archive and restore are version-preserving no-ops', () {
      final archived = CropCycleArchiveSnapshot.fromJson(
        _json(version: 9, archivedAt: '2026-12-02T10:30:00Z'),
      );
      final unarchived = CropCycleArchiveSnapshot.fromJson(_json(version: 6));
      expect(
        CropCycleArchiveIntent.archive(archived).expectedResponseVersion,
        9,
      );
      expect(
        CropCycleArchiveIntent.restore(unarchived).expectedResponseVersion,
        6,
      );
    });
  });
}

Map<String, dynamic> _json({Object? version = 1, Object? archivedAt}) => {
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
  'updated_at': '2026-10-01T10:00:00Z',
  'version': version,
  'archived_at': archivedAt,
};
