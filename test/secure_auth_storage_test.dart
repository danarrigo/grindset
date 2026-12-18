import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/data/secure_auth_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Plain extends LocalStorage {
  _Plain([this.session]);
  String? session;
  @override
  Future<void> initialize() async {}
  @override
  Future<bool> hasAccessToken() async => session != null;
  @override
  Future<String?> accessToken() async => session;
  @override
  Future<void> persistSession(String value) async => session = value;
  @override
  Future<void> removePersistedSession() async => session = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = 'sb-test-auth-token';

  test(
    'a session is kept in secure storage and not in the plain one',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final plain = _Plain();
      final storage = SecureAuthStorage(key: key, legacy: plain);

      expect(await storage.hasAccessToken(), isFalse);
      await storage.persistSession('session-1');

      expect(await storage.hasAccessToken(), isTrue);
      expect(await storage.accessToken(), 'session-1');
      expect(plain.session, isNull);
      expect(await const FlutterSecureStorage().read(key: key), 'session-1');
    },
  );

  test(
    'a session saved by an earlier version moves over once and signs in',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final plain = _Plain('old-session');
      final storage = SecureAuthStorage(key: key, legacy: plain);

      expect(await storage.hasAccessToken(), isTrue);
      expect(await storage.accessToken(), 'old-session');
      expect(await const FlutterSecureStorage().read(key: key), 'old-session');
      expect(plain.session, isNull);
      expect(await storage.accessToken(), 'old-session');
    },
  );

  test(
    'the secure session wins over a stale plain one, which is cleared on save',
    () async {
      FlutterSecureStorage.setMockInitialValues({key: 'secure-session'});
      final plain = _Plain('stale');
      final storage = SecureAuthStorage(key: key, legacy: plain);

      expect(await storage.accessToken(), 'secure-session');
      await storage.persistSession('newer');
      expect(plain.session, isNull);
      expect(await storage.accessToken(), 'newer');
    },
  );

  test('removing the session clears both places', () async {
    FlutterSecureStorage.setMockInitialValues({key: 'secure-session'});
    final plain = _Plain('stale');
    final storage = SecureAuthStorage(key: key, legacy: plain);

    await storage.removePersistedSession();

    expect(await storage.hasAccessToken(), isFalse);
    expect(plain.session, isNull);
    expect(await const FlutterSecureStorage().read(key: key), isNull);
  });
}
