import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qa3ty_app/core/networking/auth_interceptor.dart';
import 'package:qa3ty_app/core/networking/token_storage.dart';
import 'package:qa3ty_app/features/auth/data/repos/auth_repository.dart';
import 'package:qa3ty_app/features/auth/presentation/cubits/auth_cubit.dart';

void main() {
  test('login saves the returned session for later app launches', () async {
    final storage = _MemoryTokenStorage();
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = _LoginAdapter();
    final repository = RemoteAuthRepository(dio, storage);

    await repository.login(username: 'owner', password: 'secret');

    expect(await storage.getAccessToken(), 'access-token');
    expect(await storage.getRefreshToken(), 'refresh-token');
    expect(await storage.hasValidToken(), isTrue);
  });

  test('startup refreshes the saved session before loading the current user',
      () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'old-access'
      ..refreshToken = 'valid-refresh';
    final adapter = _StartupAuthAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = adapter;
    final cubit = AuthCubit(RemoteAuthRepository(dio, storage));

    await cubit.checkAuthStatus();

    expect(adapter.refreshRequests, 1);
    expect(adapter.currentUserRequests, 1);
    expect(await storage.getAccessToken(), 'new-access');
    expect(await storage.getRefreshToken(), 'new-refresh');
    expect(cubit.state, isA<Authenticated>());
    await cubit.close();
  });

  test('refresh validation failure falls back to the current access token',
      () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'still-valid-access'
      ..refreshToken = 'short-refresh-token';
    final adapter = _InvalidRefreshTokenAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = adapter;
    final cubit = AuthCubit(RemoteAuthRepository(dio, storage));

    await cubit.checkAuthStatus();

    expect(adapter.refreshRequests, 1);
    expect(adapter.currentUserRequests, 1);
    expect(await storage.getAccessToken(), 'still-valid-access');
    expect(cubit.state, isA<Authenticated>());
    await cubit.close();
  });

  test('invalid saved refresh token clears the session at startup', () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'old-access'
      ..refreshToken = 'invalid-refresh';
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = _UnauthorizedApiAdapter();
    final cubit = AuthCubit(RemoteAuthRepository(dio, storage));

    await cubit.checkAuthStatus();

    expect(cubit.state, isA<Unauthenticated>());
    expect(await storage.getAccessToken(), isNull);
    expect(await storage.getRefreshToken(), isNull);
    await cubit.close();
  });

  test('password change saves the replacement session tokens', () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'old-access'
      ..refreshToken = 'old-refresh';
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = _AuthMutationAdapter();
    final repository = RemoteAuthRepository(dio, storage);

    await repository.changePassword(
      currentPassword: 'old-password',
      newPassword: 'new-password',
    );

    expect(await storage.getAccessToken(), 'replacement-access');
    expect(await storage.getRefreshToken(), 'replacement-refresh');
  });

  test('logout sends the refresh token for the current session to the server',
      () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'access-token'
      ..refreshToken = 'refresh-token';
    final adapter = _AuthMutationAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = adapter;
    final repository = RemoteAuthRepository(dio, storage);

    await repository.logout();

    expect(adapter.logoutBody, {'refresh_token': 'refresh-token'});
    expect(await storage.getAccessToken(), isNull);
    expect(await storage.getRefreshToken(), isNull);
  });

  test('expired auth/me access token is refreshed and retried', () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'expired-access'
      ..refreshToken = 'valid-refresh';
    final apiAdapter = _ProtectedApiAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = apiAdapter;
    dio.interceptors.add(
      AuthInterceptor(
        tokenStorage: storage,
        dio: dio,
        refreshDioFactory: (options) =>
            Dio(options)..httpClientAdapter = _RefreshAdapter(),
      ),
    );

    final response = await dio.get('/auth/me');

    expect(response.statusCode, 200);
    expect(apiAdapter.authMeRequests, 2);
    expect(await storage.getAccessToken(), 'new-access');
    expect(await storage.getRefreshToken(), 'new-refresh');
  });

  test('temporary refresh failure does not clear a saved login session',
      () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'expired-access'
      ..refreshToken = 'valid-refresh';
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = _UnauthorizedApiAdapter();
    dio.interceptors.add(
      AuthInterceptor(
        tokenStorage: storage,
        dio: dio,
        refreshDioFactory: (options) =>
            Dio(options)..httpClientAdapter = _UnavailableRefreshAdapter(),
      ),
    );

    await expectLater(dio.get('/auth/me'), throwsA(isA<DioException>()));

    expect(await storage.getAccessToken(), 'expired-access');
    expect(await storage.getRefreshToken(), 'valid-refresh');
  });

  test('refresh validation errors are not reported as connectivity failures',
      () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'expired-access'
      ..refreshToken = 'short-refresh-token';
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = _UnauthorizedApiAdapter();
    var sessionExpired = false;
    dio.interceptors.add(
      AuthInterceptor(
        tokenStorage: storage,
        dio: dio,
        onSessionExpired: () => sessionExpired = true,
        refreshDioFactory: (options) =>
            Dio(options)..httpClientAdapter = _ValidationRefreshAdapter(),
      ),
    );

    await expectLater(
      dio.get('/auth/me'),
      throwsA(
        isA<DioException>().having(
          (error) => error.response?.statusCode,
          'statusCode',
          401,
        ),
      ),
    );

    expect(sessionExpired, isTrue);
    expect(await storage.getAccessToken(), isNull);
    expect(await storage.getRefreshToken(), isNull);
  });

  test('a request with an almost expired access token refreshes before sending',
      () async {
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final storage = _MemoryTokenStorage()
      ..accessToken = 'old-access'
      ..refreshToken = 'valid-refresh'
      ..expiresAt = nowSeconds - 5;
    final apiAdapter = _ProtectedApiAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = apiAdapter;
    dio.interceptors.add(
      AuthInterceptor(
        tokenStorage: storage,
        dio: dio,
        refreshDioFactory: (options) =>
            Dio(options)..httpClientAdapter = _RefreshAdapter(),
      ),
    );

    final response = await dio.get('/auth/me');

    expect(response.statusCode, 200);
    // One request only: the token was renewed before the call, so the server
    // never had to answer 401 and the user never sees a session error.
    expect(apiAdapter.authMeRequests, 1);
    expect(await storage.getAccessToken(), 'new-access');
  });

  test('a suspended account during refresh keeps the session and is reported',
      () async {
    final storage = _MemoryTokenStorage()
      ..accessToken = 'expired-access'
      ..refreshToken = 'valid-refresh';
    final dio = Dio(BaseOptions(baseUrl: 'https://test.example'))
      ..httpClientAdapter = _UnauthorizedApiAdapter();
    String? suspendedMessage;
    dio.interceptors.add(
      AuthInterceptor(
        tokenStorage: storage,
        dio: dio,
        onAccountSuspended: (message) => suspendedMessage = message,
        refreshDioFactory: (options) =>
            Dio(options)..httpClientAdapter = _SuspendedRefreshAdapter(),
      ),
    );

    await expectLater(dio.get('/auth/me'), throwsA(isA<DioException>()));

    expect(suspendedMessage, 'الحساب موقوف.');
    // Being suspended is not an expired session: the saved login stays so the
    // app can show the suspended screen instead of a login form.
    expect(await storage.getAccessToken(), 'expired-access');
    expect(await storage.getRefreshToken(), 'valid-refresh');
  });
}

class _MemoryTokenStorage implements TokenStorage {
  String? accessToken;
  String? refreshToken;
  int? expiresAt;

  @override
  Future<void> clearAll() async {
    accessToken = null;
    refreshToken = null;
  }

  @override
  Future<String?> getAccessToken() async => accessToken;

  @override
  Future<int?> getExpiresAt() async => expiresAt;

  @override
  Future<String?> getFullName() async => null;

  @override
  Future<String?> getRefreshToken() async => refreshToken;

  @override
  Future<String?> getRole() async => null;

  @override
  Future<String?> getTenantId() async => null;

  @override
  Future<String?> getUserId() async => null;

  @override
  Future<String?> getUsername() async => null;

  @override
  Future<bool> hasValidToken() async =>
      accessToken != null && accessToken!.isNotEmpty;

  @override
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
    this.accessToken = accessToken;
    this.refreshToken = refreshToken;
  }
}

class _LoginAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {
          'access_token': 'access-token',
          'refresh_token': 'refresh-token',
          'expires_at': 1795500000,
          'token_type': 'bearer',
          'user': {
            'id': 'user-id',
            'username': 'owner',
            'full_name': 'Hall Owner',
            'role': 'tenant_admin',
            'tenant_id': 'tenant-id',
          },
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ProtectedApiAdapter implements HttpClientAdapter {
  int authMeRequests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    authMeRequests++;
    if (options.headers['Authorization'] == 'Bearer new-access') {
      return ResponseBody.fromString(
        '{"success":true,"data":{"id":"user-id"}}',
        200,
      );
    }
    return _unauthorized(options);
  }

  @override
  void close({bool force = false}) {}
}

class _StartupAuthAdapter implements HttpClientAdapter {
  int refreshRequests = 0;
  int currentUserRequests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/auth/refresh') {
      refreshRequests++;
      return ResponseBody.fromString(
        '''
        {"success":true,"data":{
          "access_token":"new-access",
          "refresh_token":"new-refresh",
          "expires_at":1795500000
        }}
        ''',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (options.path == '/auth/me') {
      currentUserRequests++;
      return ResponseBody.fromString(
        '{"success":true,"data":{"id":"user-id","username":"owner"}}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    throw StateError('Unexpected request: ${options.path}');
  }

  @override
  void close({bool force = false}) {}
}

class _InvalidRefreshTokenAdapter implements HttpClientAdapter {
  int refreshRequests = 0;
  int currentUserRequests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/auth/refresh') {
      refreshRequests++;
      return ResponseBody.fromString(
        '{"success":false,"error":{"code":"validation_error","message":"String must contain at least 20 character(s)"}}',
        400,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (options.path == '/auth/me') {
      currentUserRequests++;
      return ResponseBody.fromString(
        '{"success":true,"data":{"id":"user-id","username":"owner"}}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    throw StateError('Unexpected request: ${options.path}');
  }

  @override
  void close({bool force = false}) {}
}

class _AuthMutationAdapter implements HttpClientAdapter {
  Map<String, dynamic>? logoutBody;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/auth/logout') {
      final requestBody = options.data;
      if (requestBody is Map<String, dynamic>) {
        logoutBody = requestBody;
      }
      return ResponseBody.fromString(
        '{"success":true,"data":{"logged_out":true}}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (options.path == '/auth/change-password') {
      return ResponseBody.fromString(
        '''
        {"success":true,"data":{
          "password_changed":true,
          "access_token":"replacement-access",
          "refresh_token":"replacement-refresh",
          "expires_at":1795500000
        }}
        ''',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    throw StateError('Unexpected request: ${options.path}');
  }

  @override
  void close({bool force = false}) {}
}

class _UnauthorizedApiAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      _unauthorized(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _unauthorized(RequestOptions options) => ResponseBody.fromString(
      '{"success":false,"error":{"code":"unauthorized","message":"Unauthorized"}}',
      401,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

class _RefreshAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '''
      {"success":true,"data":{
        "access_token":"new-access",
        "refresh_token":"new-refresh",
        "expires_at":1795500000,
        "user":{"id":"user-id","username":"owner","full_name":"Hall Owner","role":"tenant_admin"}
      }}
      ''',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _UnavailableRefreshAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ValidationRefreshAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '{"success":false,"error":{"code":"validation_error","message":"String must contain at least 20 character(s)"}}',
      400,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _SuspendedRefreshAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '{"success":false,"error":{"code":"account_suspended","message":"الحساب موقوف."}}',
      403,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
