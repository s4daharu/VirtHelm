import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

/// Records real top-route changes without relying on a transition animation.
final class ForegroundRouteObserver extends NavigatorObserver {
  final _stamps = Expando<ValueNotifier<Object>>();

  static ValueListenable<Object>? stampFor(ModalRoute<dynamic>? route) {
    final owner = route?.navigator;
    if (route == null || owner == null) return null;
    for (final observer in owner.widget.observers) {
      if (observer is ForegroundRouteObserver &&
          identical(observer.navigator, owner)) {
        return observer._stamps[route] ??= ValueNotifier(Object());
      }
    }
    return null;
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (identical(topRoute, previousTopRoute)) return;
    // Navigator calls this during stack mutation. Invalidate both sides:
    // callbacks captured before a cover and callbacks painted under that
    // cover cannot become actionable when the route is uncovered again.
    if (previousTopRoute != null) _stamps[previousTopRoute]?.value = Object();
    _stamps[topRoute]?.value = Object();
  }
}
