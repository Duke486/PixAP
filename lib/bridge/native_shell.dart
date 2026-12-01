import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

final nativeShell = NativeShellNavigation();

class NativeShellNavigation extends NavigatorObserver {
  static const channel = MethodChannel('pixez/rootShell');
  Route<dynamic>? _home, _top;

  void attach(Route<dynamic>? home, Future<void> Function(MethodCall) handle) {
    _home = home;
    if (_top == null && home != null && home.isCurrent) {
      _top = home;
    }
    channel.setMethodCallHandler(handle);
  }

  void detach(Route<dynamic>? home) {
    if (!identical(_home, home)) return;
    _home = null;
    channel.setMethodCallHandler(null);
    channel.invokeMethod<void>('visibility', false);
  }

  bool get atHome => _home != null && identical(_home, _top);

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _top = topRoute;
    if (Platform.isIOS && _home != null) {
      final visible = atHome;
      if (visible) {
        channel.invokeMethod<void>('visibility', true);
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!atHome) channel.invokeMethod<void>('visibility', false);
        });
      }
    }
  }
}
