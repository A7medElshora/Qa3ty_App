import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qa3ty_app/core/services/locator/get_it_locator.dart';
import 'package:qa3ty_app/core/utils/constant/app_color.dart';
import 'package:qa3ty_app/core/utils/constant/app_style.dart';
import 'package:qa3ty_app/features/auth/presentation/cubits/auth_cubit.dart';
import '../cubit/app_gate_cubit.dart';

class AppGateScreen extends StatelessWidget {
  const AppGateScreen({super.key});

  String _resolveNextRoute() {
    final authState = ServicesLocator.authCubit.state;
    if (authState is Authenticated) return '/halls';
    if (authState is AccountSuspendedState) return '/suspended';
    if (authState is SubscriptionExpiredState) return '/subscription-expired';
    return '/login';
  }

  @override
  Widget build(BuildContext context) {
    final cubit = ServicesLocator.appGateCubit;
    if (cubit.state is AppGateInitial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        cubit.checkAppGate();
      });
    }

    return PopScope(
      canPop: false,
      child: BlocProvider.value(
        value: cubit,
        child: BlocConsumer<AppGateCubit, AppGateState>(
          listener: (context, state) {
            if (state is AppGateAllowed) {
              context.pushReplacement(_resolveNextRoute());
            } else if (state is AppGateBlocked) {
              context.pushReplacement('/app-blocked');
            }
          },
          builder: (context, state) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                backgroundColor: AppColors.background,
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: state is AppGateError
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 72,
                                height: 72,
                                decoration: const BoxDecoration(
                                  color: AppColors.redBg,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  LucideIcons.wifiOff,
                                  size: 34,
                                  color: AppColors.red,
                                ),
                              ),
                              const SizedBox(height: 20),
                              Text(
                                state.message,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontFamily: AppTextStyles.fontFamily,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 24),
                              SizedBox(
                                width: double.infinity,
                                height: 50,
                                child: ElevatedButton(
                                  onPressed: () => context
                                      .read<AppGateCubit>()
                                      .checkAppGate(),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.primary,
                                    foregroundColor: AppColors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  child: const Text(
                                    'إعادة المحاولة',
                                    style: TextStyle(
                                      fontFamily: AppTextStyles.fontFamily,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : const CircularProgressIndicator(
                            color: AppColors.primary,
                          ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
