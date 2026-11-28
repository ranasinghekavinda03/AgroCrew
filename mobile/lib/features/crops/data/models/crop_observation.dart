/// Manual crop-observation categories accepted by the backend.
///
/// These values describe the subject of a farmer-authored note. In particular,
/// [pestOrDiseaseSymptom] does not represent a confirmed diagnosis.
enum CropObservationCategory {
  general('general'),
  growth('growth'),
  irrigation('irrigation'),
  pestOrDiseaseSymptom('pest_or_disease_symptom'),
  soil('soil'),
  other('other');

  const CropObservationCategory(this.wireValue);

  final String wireValue;

  static CropObservationCategory fromWire(Object? value) => switch (value) {
    'general' => CropObservationCategory.general,
    'growth' => CropObservationCategory.growth,
    'irrigation' => CropObservationCategory.irrigation,
    'pest_or_disease_symptom' => CropObservationCategory.pestOrDiseaseSymptom,
    'soil' => CropObservationCategory.soil,
    'other' => CropObservationCategory.other,
    _ => throw const FormatException('Observation category is invalid.'),
  };
}

class CropObservation {
  const CropObservation({
    required this.id,
    required this.cropCycleId,
    required this.observationDate,
    required this.category,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final int cropCycleId;

  /// UTC midnight is a stable container; only these calendar components matter.
  final DateTime observationDate;
  final CropObservationCategory category;
  final String notes;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory CropObservation.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Observation must be a JSON object.');
    }
    const requiredFields = {
      'id',
      'crop_cycle_id',
      'observation_date',
      'category',
      'notes',
      'created_at',
      'updated_at',
    };
    if (!requiredFields.every(value.containsKey)) {
      throw const FormatException('Observation response is incomplete.');
    }

    final notes = value['notes'];
    if (notes is! String ||
        notes.trim().isEmpty ||
        notes.runes.length > 10000) {
      throw const FormatException('notes is invalid.');
    }

    return CropObservation(
      id: _positiveInteger(value['id'], 'id'),
      cropCycleId: _positiveInteger(value['crop_cycle_id'], 'crop_cycle_id'),
      observationDate: _ObservationDateOnly.parse(
        value['observation_date'],
        'observation_date',
      ),
      category: CropObservationCategory.fromWire(value['category']),
      notes: notes,
      createdAt: _timestamp(value['created_at'], 'created_at'),
      updatedAt: _timestamp(value['updated_at'], 'updated_at'),
    );
  }
}

class CropObservationCreate {
  const CropObservationCreate({
    required this.observationDate,
    required this.category,
    required this.notes,
  });

  final DateTime observationDate;
  final CropObservationCategory category;
  final String notes;

  Map<String, Object?> toJson() {
    final normalizedNotes = notes.trim();
    if (normalizedNotes.isEmpty || normalizedNotes.runes.length > 10000) {
      throw const FormatException('notes is invalid.');
    }
    return {
      'observation_date': _ObservationDateOnly.format(observationDate),
      'category': category.wireValue,
      'notes': normalizedNotes,
    };
  }
}

int _positiveInteger(Object? value, String field) {
  // JavaScript JSON decoding can represent whole-valued numbers as `int`.
  // The finite check remains necessary on JavaScript targets.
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
      !_isValidCalendarDate(year, month, day) ||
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

  // SQLite fixtures can serialize timezone-naive database timestamps, while
  // PostgreSQL emits an offset. Existing AgroCrew models consistently treat
  // a naive backend timestamp as UTC rather than device-local time.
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

abstract final class _ObservationDateOnly {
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
    if (year < 1 || year > 9999 || !_isValidCalendarDate(year, month, day)) {
      throw FormatException('$field is invalid.');
    }
    return DateTime.utc(year, month, day);
  }

  static String format(DateTime value) {
    if (value.year < 1 || value.year > 9999) {
      throw const FormatException('Observation date is invalid.');
    }
    String pad(int component, int width) =>
        component.toString().padLeft(width, '0');
    return '${pad(value.year, 4)}-${pad(value.month, 2)}-${pad(value.day, 2)}';
  }
}

bool _isValidCalendarDate(int year, int month, int day) {
  final parsed = DateTime.utc(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day;
}
