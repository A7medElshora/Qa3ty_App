import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:qa3ty_app/core/networking/token_storage.dart';

typedef SessionExpiredCallback = void Function();
typedef SubscriptionExpiredCallback = void Function(String message);
typedef AccountSuspendedCallback = void Function(String message);

enum _TokenRefreshResult {
  refreshed,
  failed,
  unavailable,
  subscriptionExpired,
  accountSuspended,
}

typedef RefreshDioFactory = Dio Function(BaseOptions options);

class AuthInterceptor extends QueuedInterceptor {
  final TokenStorage tokenStorage;
  final Dio dio;
  final SessionExpiredCallback? onSessionExpired;
  final SubscriptionExpiredCallback? onSubscriptionExpired;
  final AccountSuspendedCallback? onAccountSuspended;
  final RefreshDioFactory _refreshDioFactory;

  AuthInterceptor({
    required this.tokenStorage,
    required this.dio,
    this.onSessionExpired,
    this.onSubscriptionExpired,
    this.onAccountSuspended,
    RefreshDioFactory? refreshDioFactory,
  }) : _refreshDioFactory = refreshDioFactory ?? _createRefreshDio;

  static Dio _createRefreshDio(BaseOptions options) => Dio(options);

  Completer<_TokenRefreshResult>? _refreshCompleter;

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final expiredMessage = _subscriptionExpiredMessage(response.data);
    if (expiredMessage != null) {
      onSubscriptionExpired?.call(expiredMessage);
    }
    handler.next(response);
  }

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final path = options.path;
    final isAuthPath = path.contains('/auth/login') ||
        path.contains('/auth/refresh') ||
        path.contains('/auth/logout');
    if (!isAuthPath) {
      // Renew the access token before it expires instead of waiting for the
      // server to answer 401. The token lives one hour; without this, the first
      // call after an idle hour always fails and, if the refresh then hits a
      // bad network, the user is shown a connection error for a session that
      // was still perfectly valid.
      if (await _accessTokenNeedsRefresh()) {
        final result = await _refreshSingleFlight();
        if (result == _TokenRefreshResult.accountSuspended ||
            result == _TokenRefreshResult.subscriptionExpired) {
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              error: 'account_blocked',
              message: 'الحساب غير متاح.',
            ),
          );
        }
        if (result == _TokenRefreshResult.failed) {
          await tokenStorage.clearAll();
          onSessionExpired?.call();
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
              error: 'session_expired',
              message: 'انتهت جلسة الدخول. سجّل الدخول مجددًا.',
            ),
          );
        }
      }
      final token = await tokenStorage.getAccessToken();
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $token';
      }
    }
    return handler.next(options);
  }

  /// True when the stored access token is missing an expiry it can trust or is
  /// within two minutes of expiring.
  Future<bool> _accessTokenNeedsRefresh() async {
    final token = await tokenStorage.getAccessToken();
    if (token == null || token.isEmpty) return false;
    final expiresAt = await tokenStorage.getExpiresAt();
    if (expiresAt == null || expiresAt <= 0) return false;
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return expiresAt - nowSeconds <= 120;
  }

  /// Runs one refresh for every caller that needs it at the same moment.
  Future<_TokenRefreshResult> _refreshSingleFlight() {
    final existing = _refreshCompleter;
    if (existing != null) return existing.future;
    final completer = Completer<_TokenRefreshResult>();
    _refreshCompleter = completer;
    _doRefreshToken().then((result) {
      if (!completer.isCompleted) completer.complete(result);
      if (identical(_refreshCompleter, completer)) _refreshCompleter = null;
    }).catchError((_) {
      if (!completer.isCompleted) {
        completer.complete(_TokenRefreshResult.failed);
      }
      if (identical(_refreshCompleter, completer)) _refreshCompleter = null;
    });
    return completer.future;
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final response = err.response;
    final path = err.requestOptions.path;
    final expiredMessage = _subscriptionExpiredMessage(response?.data);
    if (expiredMessage != null) {
      onSubscriptionExpired?.call(expiredMessage);
      return handler.next(err);
    }

    final isLoginOrRefreshEndpoint =
        path.contains('/auth/login') || path.contains('/auth/refresh');
    if (response?.statusCode == 401 && !isLoginOrRefreshEndpoint) {
      final refreshResult = await _refreshSingleFlight();
      if (refreshResult == _TokenRefreshResult.refreshed) {
        final newToken = await tokenStorage.getAccessToken();
        final requestOptions = err.requestOptions;
        requestOptions.headers['Authorization'] = 'Bearer $newToken';

        try {
          // Retry the request once with new token
          final retryResponse = await dio.fetch(requestOptions);
          return handler.resolve(retryResponse);
        } catch (e) {
          if (e is DioException) {
            return handler.next(e);
          }
          return handler.next(err);
        }
      } else if (refreshResult == _TokenRefreshResult.accountSuspended ||
          refreshResult == _TokenRefreshResult.subscriptionExpired) {
        // The session is blocked by the tenant or the subscription, not
        // expired: keep the tokens and let the blocked screen speak.
        return handler.next(err);
      } else if (refreshResult == _TokenRefreshResult.failed) {
        // Refresh failed: clear storage and notify AuthCubit
        await tokenStorage.clearAll();
        onSessionExpired?.call();
      } else if (refreshResult == _TokenRefreshResult.unavailable) {
        return handler.next(
          DioException(
            requestOptions: err.requestOptions,
            type: DioExceptionType.connectionError,
            error: err,
            message: 'Could not verify the saved session with the server.',
          ),
        );
      }
    }

    return handler.next(err);
  }

  Future<_TokenRefreshResult> _doRefreshToken() async {
    try {
      final refreshToken = await tokenStorage.getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) {
        return _TokenRefreshResult.failed;
      }

      // Create a fresh lightweight Dio instance to avoid interceptor recursion
      final refreshDio = _refreshDioFactory(BaseOptions(
        baseUrl: dio.options.baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      ));

      final response = await refreshDio.post(
        '/auth/refresh',
        data: {'refresh_token': refreshToken},
      );

      final expiredMessage = _subscriptionExpiredMessage(response.data);
      if (expiredMessage != null) {
        onSubscriptionExpired?.call(expiredMessage);
        return _TokenRefreshResult.subscriptionExpired;
      }
      final suspendedMessage = _accountSuspendedMessage(response.data);
      if (suspendedMessage != null) {
        onAccountSuspended?.call(suspendedMessage);
        return _TokenRefreshResult.accountSuspended;
      }

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final data = response.data as Map<String, dynamic>;
        if (data['success'] == true && data['data'] != null) {
          final payload = data['data'] as Map<String, dynamic>;
          final access = payload['access_token']?.toString();
          final refresh = payload['refresh_token']?.toString();
          final expires = (payload['expires_at'] as num?)?.toInt() ?? 0;
          final userMap = payload['user'] as Map<String, dynamic>?;

          if (access != null && refresh != null) {
            await tokenStorage.saveAuthData(
              accessToken: access,
              refreshToken: refresh,
              expiresAt: expires,
              userId: userMap?['id']?.toString(),
              username: userMap?['username']?.toString(),
              fullName: userMap?['full_name']?.toString(),
              role: userMap?['role']?.toString(),
            );
            return _TokenRefreshResult.refreshed;
          }
        }
      }
    } on DioException catch (error) {
      final expiredMessage = _subscriptionExpiredMessage(error.response?.data);
      if (expiredMessage != null) {
        onSubscriptionExpired?.call(expiredMessage);
        return _TokenRefreshResult.subscriptionExpired;
      }
      final suspendedMessage = _accountSuspendedMessage(error.response?.data);
      if (suspendedMessage != null) {
        onAccountSuspended?.call(suspendedMessage);
        return _TokenRefreshResult.accountSuspended;
      }
      final responseData = error.response?.data;
      final errorData =
          responseData is Map<String, dynamic> ? responseData['error'] : null;
      if (errorData is Map<String, dynamic> &&
          errorData['code']?.toString() == 'validation_error') {
        return _TokenRefreshResult.failed;
      }
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403) {
        return _TokenRefreshResult.failed;
      }
      return _TokenRefreshResult.unavailable;
    } catch (error, stackTrace) {
      debugPrint('Unexpected token refresh failure: $error\n$stackTrace');
      return _TokenRefreshResult.unavailable;
    }
    // A 200 the app cannot read is a server problem, not a bad session: keep the
    // tokens and let the next attempt try again instead of signing the user out.
    return _TokenRefreshResult.unavailable;
  }

  String? _accountSuspendedMessage(dynamic responseData) {
    if (responseData is! Map<String, dynamic>) return null;
    final error = responseData['error'];
    if (error is! Map<String, dynamic> ||
        error['code']?.toString() != 'account_suspended') {
      return null;
    }
    return error['message']?.toString() ?? 'الحساب موقوف.';
  }

  String? _subscriptionExpiredMessage(dynamic responseData) {
    if (responseData is! Map<String, dynamic>) return null;
    final error = responseData['error'];
    if (error is! Map<String, dynamic> ||
        error['code']?.toString() != 'subscription_expired') {
      return null;
    }
    return error['message']?.toString() ??
        'انتهى اشتراك المنشأة، يرجى التواصل مع المطور للتجديد.';
  }
}
