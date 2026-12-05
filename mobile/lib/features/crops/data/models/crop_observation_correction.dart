import 'dart:math';

import 'crop_observation.dart';

typedef CorrectionUuidGenerator = String Function();

class CropObservationCorrection {
  const CropObservationCorrection({
    required this.id,
    required this.observationId,
    required this.supersedesCorrectionId,
    required this.observationDate,
    required this.category,
    required this.notes,
    required this.reason,
    required this.createdAt,
  });

  final int id;
  final int observationId;
  final int? supersedesCorrectionId;
  final DateTime observationDate;
  final CropObservationCategory category;
  final String notes;
  final String reason;
  final DateTime createdAt;

  factory CropObservationCorrection.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Correction must be a JSON object.');
    }
    _requireExactKeys(value, const {
      'id',
      'observation_id',
      'supersedes_correction_id',
      'observation_date',
      'category',
      'notes',
      'reason',
      'created_at',
    }, 'Correction');
    return CropObservationCorrection(
      id: _positiveInteger(value['id'], 'id'),
      observationId: _positiveInteger(
        value['observation_id'],
        'observation_id',
      ),
      supersedesCorrectionId: _nullablePositiveInteger(
        value['supersedes_correction_id'],
        'supersedes_correction_id',
      ),
      observationDate: _DateOnly.parse(
        value['observation_date'],
        'observation_date',
      ),
      category: CropObservationCategory.fromWire(value['category']),
      notes: _requiredText(value['notes'], 10000, 'notes'),
      reason: _requiredText(value['reason'], 2000, 'reason'),
      createdAt: _timestamp(value['created_at'], 'created_at'),
    );
  }
}

class CropObservationCorrectionCreate {
  const CropObservationCorrectionCreate({
    required this.supersedesCorrectionId,
    required this.observationDate,
    required this.category,
    required this.notes,
    required this.reason,
  });

  final int? supersedesCorrectionId;
  final DateTime observationDate;
  final CropObservationCategory category;
  final String notes;
  final String reason;

  Map<String, Object?> toJson() {
    final predecessor = supersedesCorrectionId;
    if (predecessor != null && predecessor <= 0) {
      throw const FormatException('supersedes_correction_id is invalid.');
    }
    return {
      'supersedes_correction_id': predecessor,
      'observation_date': _DateOnly.format(observationDate),
      'category': category.wireValue,
      'notes': _requiredText(notes, 10000, 'notes').trim(),
      'reason': _requiredText(reason, 2000, 'reason').trim(),
    };
  }

  CropObservationCorrectionCreate normalized() {
    final json = toJson();
    return CropObservationCorrectionCreate(
      supersedesCorrectionId: supersedesCorrectionId,
      observationDate: _DateOnly.parse(
        json['observation_date'],
        'observation_date',
      ),
      category: category,
      notes: json['notes']! as String,
      reason: json['reason']! as String,
    );
  }
}

class CropObservationCorrectionIntent {
  const CropObservationCorrectionIntent._({
    required this.cropCycleId,
    required this.observationId,
    required this.request,
    required this.idempotencyKey,
  });

  final int cropCycleId;
  final int observationId;
  final CropObservationCorrectionCreate request;
  final String idempotencyKey;

  factory CropObservationCorrectionIntent.create({
    required int cropCycleId,
    required int observationId,
    required CropObservationCorrectionCreate request,
    CorrectionUuidGenerator uuidGenerator = generateSecureCorrectionUuid,
  }) {
    if (cropCycleId <= 0 || observationId <= 0) {
      throw const FormatException('Correction target is invalid.');
    }
    final normalized = request.normalized();
    final key = uuidGenerator();
    if (!_isUuid(key)) {
      throw const FormatException('Idempotency key is invalid.');
    }
    return CropObservationCorrectionIntent._(
      cropCycleId: cropCycleId,
      observationId: observationId,
      request: normalized,
      idempotencyKey: key.toLowerCase(),
    );
  }

  /// Test and persistence boundary for restoring an already-confirmed intent.
  factory CropObservationCorrectionIntent.withIdempotencyKey({
    required int cropCycleId,
    required int observationId,
    required CropObservationCorrectionCreate request,
    required String idempotencyKey,
  }) {
    if (cropCycleId <= 0 || observationId <= 0 || !_isUuid(idempotencyKey)) {
      throw const FormatException('Correction intent is invalid.');
    }
    return CropObservationCorrectionIntent._(
      cropCycleId: cropCycleId,
      observationId: observationId,
      request: request.normalized(),
      idempotencyKey: idempotencyKey.toLowerCase(),
    );
  }
}

String generateSecureCorrectionUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

class CropObservationLatest {
  const CropObservationLatest({
    required this.source,
    required this.observationId,
    required this.correctionId,
    required this.cropCycleId,
    required this.observationDate,
    required this.category,
    required this.notes,
    required this.createdAt,
  });

  final CropObservationLatestSource source;
  final int observationId;
  final int? correctionId;
  final int cropCycleId;
  final DateTime observationDate;
  final CropObservationCategory category;
  final String notes;
  final DateTime createdAt;

  factory CropObservationLatest.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Latest observation must be a JSON object.');
    }
    _requireExactKeys(value, const {
      'source',
      'observation_id',
      'correction_id',
      'crop_cycle_id',
      'observation_date',
      'category',
      'notes',
      'created_at',
    }, 'Latest observation');
    final source = switch (value['source']) {
      'original' => CropObservationLatestSource.original,
      'correction' => CropObservationLatestSource.correction,
      _ => throw const FormatException('Latest source is invalid.'),
    };
    final correctionId = _nullablePositiveInteger(
      value['correction_id'],
      'correction_id',
    );
    if ((source == CropObservationLatestSource.original) !=
        (correctionId == null)) {
      throw const FormatException('Latest correction identity is invalid.');
    }
    return CropObservationLatest(
      source: source,
      observationId: _positiveInteger(
        value['observation_id'],
        'observation_id',
      ),
      correctionId: correctionId,
      cropCycleId: _positiveInteger(value['crop_cycle_id'], 'crop_cycle_id'),
      observationDate: _DateOnly.parse(
        value['observation_date'],
        'observation_date',
      ),
      category: CropObservationCategory.fromWire(value['category']),
      notes: _requiredText(value['notes'], 10000, 'notes'),
      createdAt: _timestamp(value['created_at'], 'created_at'),
    );
  }
}

enum CropObservationLatestSource { original, correction }

class CropObservationCorrectionHistory {
  const CropObservationCorrectionHistory({
    required this.original,
    required this.corrections,
    required this.latest,
    required this.limit,
    required this.offset,
  });

  final CropObservation original;
  final List<CropObservationCorrection> corrections;
  final CropObservationLatest latest;
  final int limit;
  final int offset;

  factory CropObservationCorrectionHistory.fromJson(
    Object? value, {
    required int expectedCropCycleId,
    required int expectedObservationId,
    required int expectedLimit,
    required int expectedOffset,
  }) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Correction history must be a JSON object.');
    }
    _requireExactKeys(value, const {
      'original',
      'corrections',
      'latest',
      'limit',
      'offset',
    }, 'Correction history');
    final original = CropObservation.fromJson(value['original']);
    final rawCorrections = value['corrections'];
    if (rawCorrections is! List) {
      throw const FormatException('corrections is invalid.');
    }
    final corrections = rawCorrections
        .map(CropObservationCorrection.fromJson)
        .toList(growable: false);
    final latest = CropObservationLatest.fromJson(value['latest']);
    final limit = _integer(value['limit'], 'limit');
    final offset = _integer(value['offset'], 'offset');
    if (limit < 1 ||
        limit > 100 ||
        offset < 0 ||
        limit != expectedLimit ||
        offset != expectedOffset ||
        corrections.length > limit ||
        original.id != expectedObservationId ||
        original.cropCycleId != expectedCropCycleId ||
        latest.observationId != expectedObservationId ||
        latest.cropCycleId != expectedCropCycleId ||
        corrections.any(
          (item) => item.observationId != expectedObservationId,
        ) ||
        corrections.map((item) => item.id).toSet().length !=
            corrections.length) {
      throw const FormatException('Correction history identity is invalid.');
    }
    if (latest.source == CropObservationLatestSource.original) {
      if (corrections.isNotEmpty ||
          latest.observationDate != original.observationDate ||
          latest.category != original.category ||
          latest.notes != original.notes ||
          latest.createdAt != original.createdAt) {
        throw const FormatException('Original latest snapshot is invalid.');
      }
    } else {
      final matching = corrections
          .where((item) => item.id == latest.correctionId)
          .firstOrNull;
      if (matching != null &&
          (latest.observationDate != matching.observationDate ||
              latest.category != matching.category ||
              latest.notes != matching.notes ||
              latest.createdAt != matching.createdAt)) {
        throw const FormatException('Correction latest snapshot is invalid.');
      }
    }
    return CropObservationCorrectionHistory(
      original: original,
      corrections: List<CropObservationCorrection>.unmodifiable(corrections),
      latest: latest,
      limit: limit,
      offset: offset,
    );
  }
}

void _requireExactKeys(
  Map<String, dynamic> value,
  Set<String> expected,
  String name,
) {
  if (value.keys.toSet().length != expected.length ||
      !expected.every(value.containsKey)) {
    throw FormatException('$name response fields are invalid.');
  }
}

int _integer(Object? value, String field) {
  if (value is int && value.isFinite) return value;
  throw FormatException('$field is invalid.');
}

int _positiveInteger(Object? value, String field) {
  final result = _integer(value, field);
  if (result > 0) return result;
  throw FormatException('$field is invalid.');
}

int? _nullablePositiveInteger(Object? value, String field) =>
    value == null ? null : _positiveInteger(value, field);

String _requiredText(Object? value, int maximum, String field) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.trim().runes.length > maximum) {
    throw FormatException('$field is invalid.');
  }
  return value;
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
  final parsed = DateTime.tryParse(
    match.group(7) == null ? '${value}Z' : value,
  );
  if (parsed == null) throw FormatException('$field is invalid.');
  return parsed.toUtc();
}

final _timestampPattern = RegExp(
  r'^([0-9]{4})-([0-9]{2})-([0-9]{2})T'
  r'([0-9]{2}):([0-9]{2}):([0-9]{2})'
  r'(?:\.[0-9]{1,6})?(Z|[+-]([0-9]{2}):([0-9]{2}))?$',
);

abstract final class _DateOnly {
  static final _pattern = RegExp(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})$');

  static DateTime parse(Object? value, String field) {
    if (value is! String || value.length != 10) {
      throw FormatException('$field is invalid.');
    }
    final match = _pattern.firstMatch(value);
    if (match == null || match.start != 0 || match.end != value.length) {
      throw FormatException('$field is invalid.');
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (year < 1 || year > 9999 || !_validDate(year, month, day)) {
      throw FormatException('$field is invalid.');
    }
    return DateTime.utc(year, month, day);
  }

  static String format(DateTime value) {
    if (value.year < 1 ||
        value.year > 9999 ||
        !_validDate(value.year, value.month, value.day)) {
      throw const FormatException('Observation date is invalid.');
    }
    String pad(int part, int width) => part.toString().padLeft(width, '0');
    return '${pad(value.year, 4)}-${pad(value.month, 2)}-${pad(value.day, 2)}';
  }
}

bool _validDate(int year, int month, int day) {
  final value = DateTime.utc(year, month, day);
  return value.year == year && value.month == month && value.day == day;
}

bool _isUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value);

extension<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
