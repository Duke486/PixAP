import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';
import 'package:pixez/main.dart';

final _verticalPreview = Expando<PageRoute<dynamic>>();
final _rightEdgePreview = Expando<bool>();

/// Both Hero endpoints keep their screen coordinates while the route
/// controller drives the flight and reveals the stationary list underneath.
class ArtworkHeroRoute<T> extends MaterialPageRoute<T> {
  ArtworkHeroRoute({required super.builder}) : super(allowSnapshotting: false);

  static Widget? _stationary(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
    bool snapshotting,
    Widget? child,
  ) => child;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      defaultTargetPlatform == TargetPlatform.iOS
      ? _stationary
      : super.delegatedTransition;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return const CupertinoPageTransitionsBuilder().buildTransitions(
      this,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

class ArtworkPageTransitionsBuilder extends CupertinoPageTransitionsBuilder {
  const ArtworkPageTransitionsBuilder();

  @override
  DelegatedTransitionBuilder? get delegatedTransition => _backgroundTransition;

  static Widget? _backgroundTransition(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    final navigator = Navigator.of(context);
    final standard =
        const CupertinoPageTransitionsBuilder().delegatedTransition!;
    return ValueListenableBuilder<bool>(
      valueListenable: navigator.userGestureInProgressNotifier,
      builder: (context, dragging, _) {
        if (dragging && _verticalPreview[navigator] != null)
          return child ?? const SizedBox.shrink();
        final right = dragging && _rightEdgePreview[navigator] == true;
        if (!right)
          return standard(
                context,
                animation,
                secondaryAnimation,
                allowSnapshotting,
                child,
              ) ??
              const SizedBox.shrink();
        // The departing page moves left. Reveal the right side of the page
        // underneath, keeping its text and platform views in their own bounds.
        return SlideTransition(
          position: secondaryAnimation.drive(
            Tween(begin: Offset.zero, end: const Offset(1 / 3, 0)),
          ),
          transformHitTests: false,
          child: child,
        );
      },
    );
  }

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final navigator = route.navigator!;
    final contentDirection = Directionality.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: navigator.userGestureInProgressNotifier,
      child: Directionality(textDirection: contentDirection, child: child),
      builder: (_, dragging, page) {
        if (dragging && _verticalPreview[navigator] != null) {
          if (_verticalPreview[navigator] != route) return page!;
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: animation.drive(
                Tween(begin: const Offset(0, .25), end: Offset.zero),
              ),
              child: page,
            ),
          );
        }
        final fromRight = dragging && _rightEdgePreview[navigator] == true;
        return Directionality(
          textDirection: fromRight ? TextDirection.rtl : contentDirection,
          child: Builder(
            builder: (transitionContext) => super.buildTransitions(
              route,
              transitionContext,
              animation,
              secondaryAnimation,
              page!,
            ),
          ),
        );
      },
    );
  }
}

class ArtworkEdgeBack extends StatefulWidget {
  const ArtworkEdgeBack({super.key, required this.child, this.viewer = false});
  final Widget child;
  final bool viewer;

  @override
  State<ArtworkEdgeBack> createState() => _ArtworkEdgeBackState();
}

class _ArtworkEdgeBackState extends State<ArtworkEdgeBack> {
  double travel = 0;
  PageRoute<dynamic>? activeRoute;

  final pointers = <int>{};
  Offset? origin;
  bool vertical = false;
  ScrollPosition? touchedScroll;
  ScrollHoldController? hold;

  bool _atImageTop(Offset point) {
    final root = context.findRenderObject();
    if (root is! RenderBox) return false;
    final frame = root.localToGlobal(Offset.zero) & root.size;
    var eligible = false;
    void visit(RenderObject node) {
      if (node is RenderImage && node.hasSize && node.image != null) {
        final rect = MatrixUtils.transformRect(
          node.getTransformTo(null),
          Offset.zero & node.size,
        );
        if (rect.left <= point.dx &&
            point.dx <= rect.right &&
            rect.overlaps(frame)) {
          eligible = rect.top >= frame.top - 1;
        }
      } else {
        node.visitChildren(visit);
      }
    }

    root.visitChildren(visit);
    return eligible;
  }

  void down(PointerDownEvent event) {
    pointers.add(event.pointer);
    origin = null;
    if (pointers.length > 1) {
      if (vertical) endVertical(false);
      return;
    }
    touchedScroll = null;
    void findViewport(RenderObject node) {
      if (touchedScroll != null || node is RenderOffstage && node.offstage)
        return;
      if (node is RenderBox &&
          node.hasSize &&
          !(Offset.zero & node.size).contains(
            node.globalToLocal(event.position),
          ))
        return;
      if (node is RenderViewportBase &&
          axisDirectionToAxis(node.axisDirection) == Axis.vertical &&
          node.offset is ScrollPosition) {
        touchedScroll = node.offset as ScrollPosition;
        return;
      }
      node.visitChildren(findViewport);
    }

    if (!widget.viewer) context.findRenderObject()?.visitChildren(findViewport);
    if (widget.viewer
        ? _atImageTop(event.position)
        : touchedScroll != null && touchedScroll!.extentBefore <= 1) {
      origin = event.position;
    }
  }

  void move(PointerMoveEvent event, double height) {
    final start = origin;
    if (start == null ||
        pointers.length != 1 ||
        (!vertical && activeRoute != null))
      return;
    final diff = event.position - start;
    if (!vertical) {
      if (diff.dy < -8 || diff.dx.abs() > 12 && diff.dx.abs() > diff.dy) {
        origin = null;
        return;
      }
      if (diff.dy < 16 || diff.dy < diff.dx.abs() * 1.25) return;
      travel = 0;
      update(diff.dy, height, true, downward: true);
      vertical = activeRoute != null;
      if (vertical) hold = touchedScroll?.hold(() => hold = null);
    } else {
      update(event.delta.dy, height, true, downward: true);
    }
  }

  void endVertical(bool commit) {
    if (vertical) {
      finish(commit: commit && travel >= 16);
      hold?.cancel();
    }
    origin = null;
    vertical = false;
  }

  void update(double delta, double width, bool left, {bool downward = false}) {
    travel += delta;
    if (activeRoute == null) {
      final route = ModalRoute.of(context);
      if (travel <= 0 ||
          route is! PageRoute ||
          !route.isCurrent ||
          route.isFirst ||
          route.willHandlePopInternally ||
          route.popDisposition != RoutePopDisposition.pop ||
          !route.animation!.isCompleted ||
          route.navigator!.userGestureInProgress)
        return;
      activeRoute = route;
      if (downward) {
        final nav = route.navigator!;
        final gestures = nav.userGestureInProgressNotifier;
        _verticalPreview[nav] = route;
        void clear() {
          if (!gestures.value) {
            _verticalPreview[nav] = null;
            gestures.removeListener(clear);
          }
        }

        gestures.addListener(clear);
      }
      if (!left && route is! ArtworkHeroRoute) {
        final navigator = route.navigator!;
        final gestures = navigator.userGestureInProgressNotifier;
        void clearDirection() {
          if (gestures.value) return;
          _rightEdgePreview[navigator] = null;
          gestures.removeListener(clearDirection);
        }

        _rightEdgePreview[navigator] = true;
        gestures.addListener(clearDirection);
      }
      route.handleStartBackGesture(progress: 1);
    }
    activeRoute!.handleUpdateBackGestureProgress(
      progress: (1 - travel / width).clamp(.001, 1.0),
    );
  }

  void finish({bool commit = false}) {
    final route = activeRoute;
    activeRoute = null;
    if (route == null) return;
    if (!commit ||
        !route.isCurrent ||
        route.popDisposition != RoutePopDisposition.pop) {
      route.handleCancelBackGesture();
      if (route.isCurrent && route.animation?.isCompleted == false) {
        // ignore: invalid_use_of_protected_member
        route.controller?.animateTo(
          1,
          duration: const Duration(milliseconds: 140),
        );
      }
      return;
    }
    final navigator = route.navigator!;
    // Keep the slide at the current drag position and settle quickly after release.
    // ignore: invalid_use_of_protected_member
    final controller = route.controller;
    navigator.pop();
    if (controller?.isAnimating == true) {
      controller!.animateBack(0, duration: const Duration(milliseconds: 170));
    }
    route.completed.whenComplete(() {
      if (navigator.mounted) navigator.didStopUserGesture();
    });
  }

  Widget _edge(double width, {required bool left}) => Positioned(
    left: left ? 0 : null,
    right: left ? null : 0,
    top: 0,
    bottom: 0,
    width: width * (left ? .10 : .04),
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerCancel: (_) => finish(),
      child: GestureDetector(
        // Register ahead of the pager while letting taps and vertical drags hit the content.
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) {
          if (!vertical) travel = 0;
        },
        onHorizontalDragUpdate: (d) =>
            vertical ? null : update((left ? 1 : -1) * d.delta.dx, width, left),
        onHorizontalDragCancel: () {
          if (!vertical) finish();
        },
        onHorizontalDragEnd: (d) {
          if (vertical) return;
          final speed = (left ? 1 : -1) * (d.primaryVelocity ?? 0);
          finish(
            commit:
                speed > -350 && (travel >= 44 || (travel >= 16 && speed > 350)),
          );
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.iOS) return widget.child;
    // The Cupertino edge recognizer checks for a scoped callback before joining
    // the arena. Ordinary back-button requests still pass through.
    // ignore: deprecated_member_use
    return WillPopScope(
      onWillPop: () async => true,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          systemStatusBarContrastEnforced: false,
        ),
        child: LayoutBuilder(
          builder: (_, box) => Listener(
            onPointerDown: down,
            onPointerMove: (e) => move(e, box.maxHeight),
            onPointerCancel: (e) {
              pointers.remove(e.pointer);
              endVertical(false);
            },
            onPointerUp: (e) {
              pointers.remove(e.pointer);
              endVertical(true);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(clipBehavior: Clip.hardEdge, child: widget.child),
                _edge(box.maxWidth, left: true),
                Observer(
                  builder: (_) => userSetting.artworkRightEdgeBack
                      ? _edge(box.maxWidth, left: false)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
