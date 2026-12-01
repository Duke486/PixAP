import 'package:flutter/cupertino.dart'
    show CupertinoPageRoute, CupertinoPageTransitionsBuilder;
import 'package:flutter/widgets.dart';

/// Standard Apple Cupertino push/pop route used across remaining Flutter screens.
class ArtworkHeroRoute<T> extends CupertinoPageRoute<T> {
  ArtworkHeroRoute({required super.builder}) : super(allowSnapshotting: false);
}

/// Standard Apple Cupertino transitions builder (edge swipe + parallax).
class ArtworkPageTransitionsBuilder extends CupertinoPageTransitionsBuilder {
  const ArtworkPageTransitionsBuilder();
}

/// Pass-through wrapper retained for legacy Flutter detail call sites; native
/// Cupertino edge-swipe back is handled directly by `CupertinoPageRoute`.
class ArtworkEdgeBack extends StatelessWidget {
  const ArtworkEdgeBack({super.key, required this.child, this.viewer = false});
  final Widget child;
  final bool viewer;

  @override
  Widget build(BuildContext context) => child;
}
