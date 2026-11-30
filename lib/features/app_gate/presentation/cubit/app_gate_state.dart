part of 'app_gate_cubit.dart';

abstract class AppGateState extends Equatable {
  const AppGateState();

  @override
  List<Object?> get props => [];
}

class AppGateInitial extends AppGateState {
  const AppGateInitial();
}

class AppGateChecking extends AppGateState {
  const AppGateChecking();
}

class AppGateAllowed extends AppGateState {
  const AppGateAllowed();
}

class AppGateBlocked extends AppGateState {
  const AppGateBlocked();
}

class AppGateError extends AppGateState {
  final String message;

  const AppGateError(this.message);

  @override
  List<Object?> get props => [message];
}
