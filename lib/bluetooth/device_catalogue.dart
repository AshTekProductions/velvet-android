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
    this.channels = const <CatalogueChannel>[],
  });

  final String? identifier;
  final String name;
  final List<String> alsoCovers;
  final CompatibilityStatus status;
  final int vibrationMotors;
  final int? minFirmware;
  final String notes;

  /// Independently controlled channels and their protocol addressing.
  final List<CatalogueChannel> channels;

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
      vibrationMotors: m.readInt('vibrationMotors', min: 0, max: 8),
      channels: asJsonList(
        m['channels'] ?? const <Object?>[],
        'channels',
      ).map(CatalogueChannel.fromWire).toList(growable: false),
      minFirmware: m.readOptionalInt('minFirmware', min: 0),
      notes: m.readString('notes', maxLength: 600),
    );
  }

  /// Display name including product revisions reporting the same identifier.
  String get fullName =>
      alsoCovers.isEmpty ? name : '$name (also ${alsoCovers.join(', ')})';
}

/// What Velvet sent before a connection attempt stopped.
const String nothingSentMessage = 'Nothing was sent to the device.';
const String identificationOnlyMessage =
    'Velvet sent only identification requests (“DeviceType;”). '
    'No motor commands were sent.';
const String noMotorCommandsMessage = 'No motor commands were sent.';

/// Error codes for which identification requests may have been written.
const Set<String> identificationStageCodes = <String>{
  'IDENTIFY_NO_REPLY',
  'IDENTIFY_MALFORMED',
  'IDENTIFY_WRITE_FAILED',
  'IDENTIFY_FAILED',
  'MODEL_UNKNOWN',
  'MODEL_NOT_SUPPORTED',
  'MODEL_FIRMWARE_UNSUPPORTED',
};

/// Plain explanation of why connecting to or identifying a device stopped,
/// or null if [errorCode] isn't a connection-stage failure (those are shown
/// elsewhere, such as missing permissions or Bluetooth being off).
///
/// Each stage has its own wording, and each says exactly what was sent:
/// nothing, or only identification requests. It never guesses at causes it
/// has no evidence for.
String? deviceProblemMessage({
  required String? errorCode,
  required String? modelName,
  required String? modelCode,
  CatalogueEntry? entry,
}) {
  return switch (errorCode) {
    'CONNECT_FAILED' =>
      'Android reported that the connection failed. $nothingSentMessage',
    'CONNECT_TIMEOUT' =>
      'The device didn\'t accept a connection within 20 seconds. '
          '$nothingSentMessage',
    'DISCONNECTED_DURING_SETUP' =>
      'The connection dropped before setup finished. $noMotorCommandsMessage',
    'SETUP_TIMEOUT' =>
      'Connected, but setup didn\'t finish within 20 seconds. '
          '$noMotorCommandsMessage',
    'DISCOVERY_FAILED' =>
      'Connected, but Android couldn\'t read the device\'s services. '
          '$nothingSentMessage',
    'NO_KNOWN_SERVICE' =>
      'Connected, but the device doesn\'t offer a Lovense control service '
          'Velvet recognises. $nothingSentMessage',
    'MISSING_CHARACTERISTIC' =>
      'Connected, but the device\'s Lovense service is missing a part Velvet '
          'needs to talk to it. $nothingSentMessage',
    'NOTIFY_FAILED' =>
      'Connected, but replies from the device couldn\'t be switched on, so '
          'its model can\'t be checked. $nothingSentMessage',
    'IDENTIFY_NO_REPLY' =>
      'Connected, but the device didn\'t answer when asked which model it '
          'is. $identificationOnlyMessage',
    'IDENTIFY_WRITE_FAILED' =>
      'Connected, but Android couldn\'t deliver the request asking the '
          'device which model it is. $noMotorCommandsMessage',
    'IDENTIFY_MALFORMED' =>
      'The device answered, but Velvet couldn\'t read a model from its '
          'reply. $identificationOnlyMessage',
    'IDENTIFY_FAILED' =>
      'Velvet couldn\'t confirm which model this is. '
          '$identificationOnlyMessage',
    'LINK_LOST' => 'The connection to the device was lost.',
    'MODEL_UNKNOWN' =>
      'This is a Lovense model Velvet doesn\'t recognise'
          '${modelCode == null ? '' : ' (it reports “$modelCode”)'}. '
          '$identificationOnlyMessage',
    'MODEL_FIRMWARE_UNSUPPORTED' =>
      '${modelName ?? 'This device'} needs firmware '
          '${entry?.minFirmware ?? 'newer than it reports'} or later for '
          'Velvet. $identificationOnlyMessage',
    'MODEL_NOT_SUPPORTED' when entry != null =>
      '${modelName ?? entry.name}: ${entry.status.label}. '
          '${_firstSentence(entry.notes)} $identificationOnlyMessage',
    'MODEL_NOT_SUPPORTED' =>
      '${modelName ?? 'This model'} isn\'t supported. '
          '$identificationOnlyMessage',
    _ => null,
  };
}

String _firstSentence(String text) {
  final int end = text.indexOf('. ');
  return end < 0 ? text : text.substring(0, end + 1);
}

/// One channel of a catalogue model: its neutral label, how the protocol
/// addresses it, and its physical position once verified (else null).
@immutable
class CatalogueChannel {
  const CatalogueChannel({
    required this.label,
    required this.address,
    this.placement,
  });

  final String label;
  final String address;
  final String? placement;

  static CatalogueChannel fromWire(Object? raw) {
    final JsonMap m = asJsonMap(raw, 'channel');
    return CatalogueChannel(
      label: m.readString('label', maxLength: 32),
      address: m.readString('address', maxLength: 32),
      placement: m.readOptionalString('placement', maxLength: 32),
    );
  }
}
