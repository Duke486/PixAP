import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Paints the last image a little slower than its scroll view. The following
/// details sliver paints above it; hit testing and the hero use the same offset.
class ArtworkScrollCover extends SingleChildRenderObjectWidget {
  const ArtworkScrollCover({
    super.key,
    required super.child,
    required this.controller,
    this.reflectionExtent = 0,
  });
  final ScrollController controller;
  final double reflectionExtent;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _ScrollCover(controller, reflectionExtent);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _ScrollCover renderObject,
  ) {
    renderObject.controller = controller;
    renderObject.reflectionExtent = reflectionExtent;
  }
}

class _ScrollCover extends RenderProxyBox {
  _ScrollCover(this._controller, this.reflectionExtent);
  double reflectionExtent;
  ScrollController _controller;
  double _dy = 0;

  @override
  bool get alwaysNeedsCompositing => child != null;
  set controller(ScrollController value) {
    if (_controller == value) return;
    if (attached) _controller.removeListener(markNeedsPaint);
    _controller = value;
    if (attached) _controller.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _controller.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport == null || !_controller.hasClients || size.height == 0) {
      _dy = 0;
      super.paint(context, offset);
      return;
    }
    final window = _controller.position.viewportDimension;
    final start =
        viewport.getOffsetToReveal(this, 0).offset +
        size.height -
        reflectionExtent -
        window * .4;
    final travel = (_controller.offset - math.max(0.0, start)).clamp(
      0.0,
      math.min(size.height, window),
    );
    _dy = travel * .27;
    super.paint(context, offset + Offset(0, _dy));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: Offset(0, _dy),
        position: position,
        hitTest: (result, point) =>
            super.hitTestChildren(result, position: point),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    super.applyPaintTransform(child, transform);
    transform.translateByDouble(0, _dy, 0, 1);
  }
}
