/// Strict, allocation-light helpers for reading untrusted maps (platform
/// channel payloads, database JSON, backup files). Every accessor throws a
/// [FormatException] instead of silently coercing bad data.
library;

typedef JsonMap = Map<String, Object?>;

/// Converts a platform/JSON map with arbitrary key types into a [JsonMap].
JsonMap asJsonMap(Object? value, String field) {
  if (value is! Map) throw FormatException('Expected object for $field');
  final JsonMap result = <String, Object?>{};
  for (final MapEntry<Object?, Object?> entry in value.entries) {
    final Object? key = entry.key;
    if (key is! String) throw FormatException('Non-string key in $field');
    result[key] = entry.value;
  }
  return result;
}

List<Object?> asJsonList(Object? value, String field) {
  if (value is! List) throw FormatException('Expected list for $field');
  return value;
}

extension JsonRead on JsonMap {
  String readString(String key, {int maxLength = 4096}) {
    final Object? v = this[key];
    if (v is! String) throw FormatException('Expected string for $key');
    if (v.length > maxLength) throw FormatException('$key too long');
    return v;
  }

  String? readOptionalString(String key, {int maxLength = 4096}) {
    final Object? v = this[key];
    if (v == null) return null;
    if (v is! String) throw FormatException('Expected string for $key');
    if (v.length > maxLength) throw FormatException('$key too long');
    return v;
  }

  int readInt(String key, {int? min, int? max}) {
    final Object? v = this[key];
    if (v is! int) throw FormatException('Expected integer for $key');
    if ((min != null && v < min) || (max != null && v > max)) {
      throw FormatException('$key out of range');
    }
    return v;
  }

  int? readOptionalInt(String key, {int? min, int? max}) {
    if (this[key] == null) return null;
    return readInt(key, min: min, max: max);
  }

  double readDouble(String key, {double? min, double? max}) {
    final Object? v = this[key];
    if (v is! num) throw FormatException('Expected number for $key');
    final double d = v.toDouble();
    if (d.isNaN || (min != null && d < min) || (max != null && d > max)) {
      throw FormatException('$key out of range');
    }
    return d;
  }

  bool readBool(String key) {
    final Object? v = this[key];
    if (v is! bool) throw FormatException('Expected boolean for $key');
    return v;
  }

  bool? readOptionalBool(String key) {
    final Object? v = this[key];
    if (v == null) return null;
    if (v is! bool) throw FormatException('Expected boolean for $key');
    return v;
  }

  T readEnum<T extends Enum>(String key, List<T> values) {
    final String name = readString(key, maxLength: 64);
    for (final T value in values) {
      if (value.name == name) return value;
    }
    throw FormatException('Unknown value for $key');
  }

  T? readOptionalEnum<T extends Enum>(String key, List<T> values) {
    if (this[key] == null) return null;
    return readEnum(key, values);
  }

  JsonMap readMap(String key) => asJsonMap(this[key], key);

  JsonMap? readOptionalMap(String key) =>
      this[key] == null ? null : asJsonMap(this[key], key);
}

/// Native code uses SCREAMING_CASE enum names; Dart uses camelCase.
String enumToWire(Enum value) => value.name
    .replaceAllMapped(RegExp('[A-Z]'), (Match m) => '_${m[0]}')
    .toUpperCase();

T enumFromWire<T extends Enum>(String wire, List<T> values, String field) {
  for (final T value in values) {
    if (enumToWire(value) == wire) return value;
  }
  throw FormatException('Unknown $field: $wire');
}

T? optionalEnumFromWire<T extends Enum>(
  Object? wire,
  List<T> values,
  String field,
) {
  if (wire == null) return null;
  if (wire is! String) throw FormatException('Expected string for $field');
  return enumFromWire(wire, values, field);
}
