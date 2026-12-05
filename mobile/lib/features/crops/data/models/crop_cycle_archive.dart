import 'crop_cycle.dart';

enum CropCycleArchiveAction { archive, restore }

class CropCycleArchiveSnapshot {
  const CropCycleArchiveSnapshot({
    required this.cropCycle,
    required this.version,
    required this.archivedAt,
  });

  final CropCycle cropCycle;
  final int version;
  final DateTime? archivedAt;

  int get cropCycleId => cropCycle.id;
  bool get isArchived => archivedAt != null;

  factory CropCycleArchiveSnapshot.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('CropCycle lifecycle must be a JSON object.');
    }
    if (!value.containsKey('version') || !value.containsKey('archived_at')) {
      throw const FormatException(
        'CropCycle lifecycle response is incomplete.',
      );
    }
    final version = _positiveInteger(value['version'], 'version');
    final rawArchivedAt = value['archived_at'];
    final archivedAt = rawArchivedAt == null
        ? null
        : _timestamp(rawArchivedAt, 'archived_at');
    return CropCycleArchiveSnapshot(
      cropCycle: CropCycle.fromJson(value),
      version: version,
      archivedAt: archivedAt,
    );
  }
}

class CropCycleArchiveIntent {
  const CropCycleArchiveIntent._({
    required this.cropCycleId,
    required this.expectedVersion,
    required this.action,
    required this.wasArchived,
  });

  final int cropCycleId;
  final int expectedVersion;
  final CropCycleArchiveAction action;
  final bool wasArchived;

  bool get requestedArchivedState => action == CropCycleArchiveAction.archive;
  bool get isStateTransition => wasArchived != requestedArchivedState;
  int get expectedResponseVersion =>
      isStateTransition ? expectedVersion + 1 : expectedVersion;

  factory CropCycleArchiveIntent.archive(CropCycleArchiveSnapshot snapshot) =>
      CropCycleArchiveIntent._fromSnapshot(
        snapshot,
        CropCycleArchiveAction.archive,
      );

  factory CropCycleArchiveIntent.restore(CropCycleArchiveSnapshot snapshot) =>
      CropCycleArchiveIntent._fromSnapshot(
        snapshot,
        CropCycleArchiveAction.restore,
      );

  factory CropCycleArchiveIntent._fromSnapshot(
    CropCycleArchiveSnapshot snapshot,
    CropCycleArchiveAction action,
  ) {
    if (snapshot.cropCycleId <= 0 || snapshot.version <= 0) {
      throw const FormatException('CropCycle lifecycle intent is invalid.');
    }
    return CropCycleArchiveIntent._(
      cropCycleId: snapshot.cropCycleId,
      expectedVersion: snapshot.version,
      action: action,
      wasArchived: snapshot.isArchived,
    );
  }
}

int _positiveInteger(Object? value, String field) {
  if (value is int && value.isFinite && value > 0) return value;
  throw FormatException('$field is invalid.');
}

DateTime _timestamp(Object? value, String field) {
  if (value is! String) throw FormatException('$field is invalid.');
  final match = _timestampPattern.firstMatch(value);
  if (match == null || match.start != 0 || match.end != value.length) {
    throw FormatException('$field is invalid.');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final second = int.parse(match.group(6)!);
  if (year < 1 ||
      year > 9999 ||
      !_validDate(year, month, day) ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    throw FormatException('$field is invalid.');
  }
  final offsetHour = match.group(8);
  final offsetMinute = match.group(9);
  if (offsetHour != null &&
      (int.parse(offsetHour) > 23 || int.parse(offsetMinute!) > 59)) {
    throw FormatException('$field is invalid.');
  }
  final normalized = match.group(7) == null ? '${value}Z' : value;
  final parsed = DateTime.tryParse(normalized);
  if (parsed == null) throw FormatException('$field is invalid.');
  return parsed.toUtc();
}

final _timestampPattern = RegExp(
  r'^([0-9]{4})-([0-9]{2})-([0-9]{2})T'
  r'([0-9]{2}):([0-9]{2}):([0-9]{2})'
  r'(?:\.[0-9]{1,6})?(Z|[+-]([0-9]{2}):([0-9]{2}))?$',
);

bool _validDate(int year, int month, int day) {
  final parsed = DateTime.utc(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day;
}
