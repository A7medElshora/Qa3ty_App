import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:qa3ty_app/core/config/env.dart';

/// Future-proof abstraction for application gating configuration.
/// Can be backed by Firebase Remote Config, REST API, Firestore, or a License server
/// without changing [AppGateCubit] or UI.
abstract class RemoteConfigService {
  Future<void> initialize();
  Future<bool> fetchAndActivate();
  bool getBool(String key);
}

class FirebaseRemoteConfigService implements RemoteConfigService {
  static const String appEnabledKey = 'app_enabled';

  final FirebaseRemoteConfig _remoteConfig;
  bool _initialized = false;

  FirebaseRemoteConfigService({FirebaseRemoteConfig? remoteConfig})
      : _remoteConfig = remoteConfig ?? FirebaseRemoteConfig.instance;

  @override
  Future<void> initialize() async {
    if (_initialized) return;

    final minimumFetchInterval = AppConfig.current.isDevelopment
        ? Duration.zero
        : const Duration(hours: 1);

    await _remoteConfig.setConfigSettings(
      RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 10),
        minimumFetchInterval: minimumFetchInterval,
      ),
    );

    await _remoteConfig.setDefaults(const <String, dynamic>{
      appEnabledKey: true,
    });

    _initialized = true;
  }

  @override
  Future<bool> fetchAndActivate() async {
    await initialize();
    try {
      return await _remoteConfig.fetchAndActivate().timeout(
            const Duration(seconds: 10),
          );
    } catch (error) {
      debugPrint('RemoteConfigService fetchAndActivate failed: $error');
      rethrow;
    }
  }

  @override
  bool getBool(String key) {
    return _remoteConfig.getBool(key);
  }
}
