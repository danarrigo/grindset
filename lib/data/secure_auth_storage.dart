import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Keeps the sign-in session in the system's secure storage (the Windows
/// Data Protection API, the Android Keystore). A session saved by an earlier
/// version in [legacy] is moved over the first time it is read.
class SecureAuthStorage extends LocalStorage {
  SecureAuthStorage({
    required this.key,
    required this.legacy,
    FlutterSecureStorage? secure,
  }) : _secure = secure ?? const FlutterSecureStorage();

  final String key;
  final LocalStorage legacy;
  final FlutterSecureStorage _secure;

  @override
  Future<void> initialize() => legacy.initialize();

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() async {
    try {
      final saved = await _secure.read(key: key);
      if (saved != null) return saved;
      final old = await legacy.accessToken();
      if (old == null) return null;
      await _secure.write(key: key, value: old);
      if (await _secure.read(key: key) == old) {
        await legacy.removePersistedSession();
      }
      return old;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    await _secure.write(key: key, value: persistSessionString);
    await legacy.removePersistedSession();
  }

  @override
  Future<void> removePersistedSession() async {
    try {
      await _secure.delete(key: key);
    } finally {
      await legacy.removePersistedSession();
    }
  }
}
