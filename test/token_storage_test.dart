import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:qa3ty_app/core/networking/token_storage.dart';

void main() {
  test('corrupted encrypted auth data is cleared and treated as signed out',
      () async {
    final secureStorage = _FailingSecureStorage(
      PlatformException(
        code: 'Exception encountered',
        message: 'read',
        details: 'javax.crypto.BadPaddingException: BAD_DECRYPT',
      ),
    );
    final tokenStorage = TokenStorage(secureStorage);

    expect(await tokenStorage.hasValidToken(), isFalse);
    expect(secureStorage.deletedKeys, contains('access_token'));
    expect(secureStorage.deletedKeys, contains('refresh_token'));
    expect(secureStorage.deletedAll, isFalse);
  });

  test('unrelated secure storage errors remain visible', () async {
    final secureStorage = _FailingSecureStorage(
      PlatformException(code: 'storage_error', message: 'read failed'),
    );
    final tokenStorage = TokenStorage(secureStorage);

    await expectLater(
      tokenStorage.getAccessToken(),
      throwsA(isA<PlatformException>()),
    );
    expect(secureStorage.deletedKeys, isEmpty);
  });
}

class _FailingSecureStorage implements FlutterSecureStorage {
  final PlatformException error;
  final List<String> deletedKeys = [];
  bool deletedAll = false;

  _FailingSecureStorage(this.error);

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw error;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deletedKeys.add(key);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deletedAll = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
