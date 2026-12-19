import 'package:flutter/widgets.dart';

/// Refetches list data every time the screen becomes visible again.
///
/// Works for both cases the app uses: a screen pushed as a new route (its
/// `initState` already fetches) and a tab that is kept alive inside the
/// bottom-navigation stack, where the framework only toggles `TickerMode`
/// instead of rebuilding the screen.
mixin RefreshOnVisible<T extends StatefulWidget> on State<T> {
  bool? _wasVisible;

  /// Called when the screen becomes visible after the first frame.
  Future<void> onScreenVisible();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.of(context);
    final was = _wasVisible;
    _wasVisible = visible;
    if (was == false && visible) {
      onScreenVisible();
    }
  }
}

/// Same behaviour as [RefreshOnVisible], for stateless screens that read a
/// cubit instead of holding their own list state.
class RefreshOnVisibleView extends StatefulWidget {
  const RefreshOnVisibleView({
    super.key,
    required this.onVisible,
    required this.child,
  });

  final Future<void> Function() onVisible;
  final Widget child;

  @override
  State<RefreshOnVisibleView> createState() => _RefreshOnVisibleViewState();
}

class _RefreshOnVisibleViewState extends State<RefreshOnVisibleView> {
  bool? _wasVisible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.of(context);
    final was = _wasVisible;
    _wasVisible = visible;
    if (was == false && visible) {
      widget.onVisible();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
