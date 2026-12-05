import 'package:flutter/services.dart';

import '../core/json_read.dart';

enum PermissionGroup { scan, connect, notifications }

enum BackupCryptoFailure {
  wrongPasswordOrCorrupt,
  notABackup,
  unsupportedVersion,
  tooLarge,
  invalidPassword,
}

class BackupCryptoException implements Exception {
  const BackupCryptoException(this.failure);
  final BackupCryptoFailure failure;
}

class DocumentException implements Exception {
  const DocumentException(this.code);
  final String code;
}

class AppInfo {
  const AppInfo({
    required this.versionName,
    required this.versionCode,
    required this.sdkInt,
    required this.dataDirectory,
  });

  final String versionName;
  final int versionCode;
  final int sdkInt;
  final String dataDirectory;
}

/// Android system integration: permissions, Storage Access Framework, window
/// privacy, backup encryption (JCA) and uninstall.
abstract interface class SystemBridge {
  Future<bool> hasPermissions(PermissionGroup group);
  Future<bool> requestPermissions(PermissionGroup group);
  Future<bool> bluetoothEnabled();
  Future<bool> requestEnableBluetooth();
  Future<bool> locationServicesRequired();
  Future<bool> locationServicesEnabled();
  Future<void> openLocationSettings();
  Future<void> openAppSettings();
  Future<void> setSecureWindow(bool enabled);
  Future<void> setRecentsHidden(bool enabled);

  /// Returns false if the user cancelled the save dialog.
  Future<bool> saveDocument(String fileName, Uint8List bytes);

  /// Returns null if the user cancelled.
  Future<Uint8List?> openDocument();
  Future<Uint8List> encryptBackup(Uint8List plain, String password);
  Future<Uint8List> decryptBackup(Uint8List blob, String password);
  Future<void> openUninstall();
  Future<AppInfo> appInfo();
}

class MethodChannelSystemBridge implements SystemBridge {
  static const MethodChannel _channel = MethodChannel('app.velvet/system');

  Map<String, Object?> _group(PermissionGroup g) => <String, Object?>{
    'group': g.name,
  };

  @override
  Future<bool> hasPermissions(PermissionGroup group) async =>
      await _channel.invokeMethod<bool>('permissionStatus', _group(group)) ??
      false;

  @override
  Future<bool> requestPermissions(PermissionGroup group) async =>
      await _channel.invokeMethod<bool>('requestPermissions', _group(group)) ??
      false;

  @override
  Future<bool> bluetoothEnabled() async =>
      await _channel.invokeMethod<bool>('bluetoothEnabled') ?? false;

  @override
  Future<bool> requestEnableBluetooth() async {
    try {
      return await _channel.invokeMethod<bool>('requestEnableBluetooth') ??
          false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> locationServicesRequired() async =>
      await _channel.invokeMethod<bool>('locationServicesRequired') ?? false;

  @override
  Future<bool> locationServicesEnabled() async =>
      await _channel.invokeMethod<bool>('locationServicesEnabled') ?? false;

  @override
  Future<void> openLocationSettings() =>
      _channel.invokeMethod<void>('openLocationSettings');

  @override
  Future<void> openAppSettings() =>
      _channel.invokeMethod<void>('openAppSettings');

  @override
  Future<void> setSecureWindow(bool enabled) => _channel.invokeMethod<void>(
    'setSecureWindow',
    <String, Object?>{'enabled': enabled},
  );

  @override
  Future<void> setRecentsHidden(bool enabled) => _channel.invokeMethod<void>(
    'setRecentsHidden',
    <String, Object?>{'enabled': enabled},
  );

  @override
  Future<bool> saveDocument(String fileName, Uint8List bytes) async {
    try {
      return await _channel.invokeMethod<bool>(
            'createDocument',
            <String, Object?>{'fileName': fileName, 'bytes': bytes},
          ) ??
          false;
    } on PlatformException catch (e) {
      throw DocumentException(e.code);
    }
  }

  @override
  Future<Uint8List?> openDocument() async {
    try {
      return await _channel.invokeMethod<Uint8List>('openDocument');
    } on PlatformException catch (e) {
      throw DocumentException(e.code);
    }
  }

  @override
  Future<Uint8List> encryptBackup(Uint8List plain, String password) => _crypto(
    'encryptBackup',
    <String, Object?>{'plain': plain, 'password': password},
  );

  @override
  Future<Uint8List> decryptBackup(Uint8List blob, String password) => _crypto(
    'decryptBackup',
    <String, Object?>{'blob': blob, 'password': password},
  );

  Future<Uint8List> _crypto(String method, Map<String, Object?> args) async {
    try {
      final Uint8List? out = await _channel.invokeMethod<Uint8List>(
        method,
        args,
      );
      if (out == null) {
        throw const BackupCryptoException(BackupCryptoFailure.notABackup);
      }
      return out;
    } on PlatformException catch (e) {
      throw BackupCryptoException(
        enumFromWire(e.code, BackupCryptoFailure.values, 'failure'),
      );
    } on FormatException {
      throw const BackupCryptoException(BackupCryptoFailure.notABackup);
    }
  }

  @override
  Future<void> openUninstall() => _channel.invokeMethod<void>('openUninstall');

  @override
  Future<AppInfo> appInfo() async {
    final JsonMap m = asJsonMap(
      await _channel.invokeMethod<Object?>('appInfo'),
      'appInfo',
    );
    return AppInfo(
      versionName: m.readString('versionName', maxLength: 64),
      versionCode: m.readInt('versionCode'),
      sdkInt: m.readInt('sdkInt'),
      dataDirectory: m.readString('dataDir'),
    );
  }
}
