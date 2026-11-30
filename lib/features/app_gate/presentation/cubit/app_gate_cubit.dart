import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:qa3ty_app/core/services/remote_config_service.dart';

part 'app_gate_state.dart';

class AppGateCubit extends Cubit<AppGateState> {
  static const String _appEnabledKey = 'app_enabled';

  final RemoteConfigService _remoteConfigService;

  AppGateCubit(this._remoteConfigService) : super(const AppGateInitial());

  Future<void> checkAppGate() async {
    if (state is AppGateChecking) return;
    emit(const AppGateChecking());

    try {
      await _remoteConfigService.initialize();
      await _remoteConfigService.fetchAndActivate();
      final isEnabled = _remoteConfigService.getBool(_appEnabledKey);

      if (isEnabled) {
        emit(const AppGateAllowed());
      } else {
        emit(const AppGateBlocked());
      }
    } catch (_) {
      emit(const AppGateError('تعذر التحقق من حالة التطبيق. حاول مرة أخرى.'));
    }
  }
}
