import 'package:flutter/foundation.dart';

import '../core/json_read.dart';

/// Mirrors native `CompatibilityStatus`. Order is the display order.
enum CompatibilityStatus {
  hardwareValidated,
  protocolImplemented,
  underInvestigation,
  unsupported,
}

extension CompatibilityStatusText on CompatibilityStatus {
  String get label => switch (this) {
    CompatibilityStatus.hardwareValidated => 'Hardware validated',
    CompatibilityStatus.protocolImplemented =>
      'Protocol implemented — physical testing outstanding',
    CompatibilityStatus.underInvestigation => 'Under investigation',
    CompatibilityStatus.unsupported => 'Unsupported',
  };

  bool get controllable =>
      this == CompatibilityStatus.hardwareValidated ||
      this == CompatibilityStatus.protocolImplemented;
}

/// One model from the native registry (the single source of truth: the same
/// table decides what Velvet will actually control).
@immutable
class CatalogueEntry {
  const CatalogueEntry({
    required this.identifier,
    required this.name,
    required this.alsoCovers,
    required this.status,
    required this.vibrationMotors,
    required this.minFirmware,
    required this.notes,
  });

  final String? identifier;
  final String name;
  final List<String> alsoCovers;
  final CompatibilityStatus status;
  final int vibrationMotors;
  final int? minFirmware;
  final String notes;

  static CatalogueEntry fromWire(Object? raw) {
    final JsonMap m = asJsonMap(raw, 'catalogueEntry');
    return CatalogueEntry(
      identifier: m.readOptionalString('identifier', maxLength: 16),
      name: m.readString('name', maxLength: 64),
      alsoCovers: asJsonList(
        m['alsoCovers'] ?? const <Object?>[],
        'alsoCovers',
      ).map((Object? e) => e! as String).toList(),
      status: switch (m.readString('status', maxLength: 32)) {
        'HARDWARE_VALIDATED' => CompatibilityStatus.hardwareValidated,
        'PROTOCOL_IMPLEMENTED' => CompatibilityStatus.protocolImplemented,
        'UNDER_INVESTIGATION' => CompatibilityStatus.underInvestigation,
        'UNSUPPORTED' => CompatibilityStatus.unsupported,
        final String s => throw FormatException('Unknown status: $s'),
      },
      vibrationMotors: m.readInt('vibrationMotors', min: 0, max: 4),
      minFirmware: m.readOptionalInt('minFirmware', min: 0),
      notes: m.readString('notes', maxLength: 600),
    );
  }

  /// Display name including product revisions reporting the same identifier.
  String get fullName =>
      alsoCovers.isEmpty ? name : '$name (also ${alsoCovers.join(', ')})';
}

/// Plain explanation for a device Velvet identified but will not control.
/// Every case states that nothing was sent to the device.
String unsupportedDeviceMessage({
  required String? errorCode,
  required String? modelName,
  required String? modelCode,
  CatalogueEntry? entry,
}) {
  const String nothingSent = 'No commands were sent to it.';
  return switch (errorCode) {
    'MODEL_UNKNOWN' =>
      'This is a Lovense model Velvet doesn\'t recognise'
          '${modelCode == null ? '' : ' (it reports “$modelCode”)'}. $nothingSent',
    'MODEL_FIRMWARE_UNSUPPORTED' =>
      '${modelName ?? 'This device'} needs firmware '
          '${entry?.minFirmware ?? 'newer than it reports'} or later for Velvet. $nothingSent',
    'IDENTIFY_FAILED' =>
      'Velvet couldn\'t confirm which model this is. $nothingSent '
          'Make sure it isn\'t connected to another app, then try again.',
    _ when entry == null =>
      '${modelName ?? 'This model'} isn\'t supported. $nothingSent',
    _ =>
      '${modelName ?? entry.name}: ${entry.status.label}. '
          '${_firstSentence(entry.notes)} $nothingSent',
  };
}

String _firstSentence(String text) {
  final int end = text.indexOf('. ');
  return end < 0 ? text : text.substring(0, end + 1);
}
