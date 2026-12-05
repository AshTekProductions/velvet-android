import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Holds the random database key in Android Keystore-backed secure storage.
abstract interface class DatabaseKeyStore {
  /// Returns the existing key, or null if none has been created.
  Future<String?> readKey();

  /// Creates and stores a new random 256-bit key.
  Future<String> createKey();

  Future<void> deleteKey();
}

class SecureDatabaseKeyStore implements DatabaseKeyStore {
  SecureDatabaseKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const String _keyName = 'velvet.database.key.v1';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> readKey() => _storage.read(key: _keyName);

  @override
  Future<String> createKey() async {
    final Random random = Random.secure();
    final String key = List<String>.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await _storage.write(key: _keyName, value: key);
    return key;
  }

  @override
  Future<void> deleteKey() => _storage.delete(key: _keyName);
}
