import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TokenStorage {
  final FlutterSecureStorage _storage;

  const TokenStorage([this._storage = const FlutterSecureStorage()]);

  static const _keyAccessToken = 'access_token';
  static const _keyRefreshToken = 'refresh_token';
  static const _keyExpiresAt = 'expires_at';
  static const _keyUserId = 'user_id';
  static const _keyUsername = 'username';
  static const _keyFullName = 'full_name';
  static const _keyRole = 'role';
  static const _keyTenantId = 'tenant_id';
  static const _authKeys = [
    _keyAccessToken,
    _keyRefreshToken,
    _keyExpiresAt,
    _keyUserId,
    _keyUsername,
    _keyFullName,
    _keyRole,
    _keyTenantId,
  ];

  Future<void> saveAuthData({
    required String accessToken,
    required String refreshToken,
    required int expiresAt,
    String? userId,
    String? username,
    String? fullName,
    String? role,
    String? tenantId,
  }) async {
    await Future.wait([
      _storage.write(key: _keyAccessToken, value: accessToken),
      _storage.write(key: _keyRefreshToken, value: refreshToken),
      _storage.write(key: _keyExpiresAt, value: expiresAt.toString()),
      if (userId != null) _storage.write(key: _keyUserId, value: userId),
      if (username != null) _storage.write(key: _keyUsername, value: username),
      if (fullName != null) _storage.write(key: _keyFullName, value: fullName),
      if (role != null) _storage.write(key: _keyRole, value: role),
      if (tenantId != null) _storage.write(key: _keyTenantId, value: tenantId),
    ]);
  }

  Future<String?> getAccessToken() => _read(_keyAccessToken);
  Future<String?> getRefreshToken() => _read(_keyRefreshToken);

  Future<int?> getExpiresAt() async {
    final val = await _read(_keyExpiresAt);
    return val != null ? int.tryParse(val) : null;
  }

  Future<String?> getUserId() => _read(_keyUserId);
  Future<String?> getUsername() => _read(_keyUsername);
  Future<String?> getFullName() => _read(_keyFullName);
  Future<String?> getRole() => _read(_keyRole);
  Future<String?> getTenantId() => _read(_keyTenantId);

  Future<bool> hasValidToken() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  Future<void> clearAll() async {
    await _storage.deleteAll();
  }

  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key);
    } on PlatformException catch (error) {
      final errorText = error.toString().toLowerCase();
      if (!errorText.contains('badpaddingexception') &&
          !errorText.contains('bad_decrypt')) {
        rethrow;
      }

      debugPrint(
        'Secure auth storage could not be decrypted; clearing saved session.',
      );
      await Future.wait(_authKeys.map((key) => _storage.delete(key: key)));
      return null;
    }
  }
}
