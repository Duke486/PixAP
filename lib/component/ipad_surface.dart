import 'package:pixez/bridge/pixez_data_bridge.dart';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show Drag;
import 'package:flutter/cupertino.dart' show CupertinoColors;
import 'package:material_ui/material_ui.dart';

// UIKit identifies the device even when an iPad window is phone-sized.
bool _isIPhone = false;
bool get isIPhone => _isIPhone;

Future<void> initializeAppleDevice() async {
  _isIPhone = await PixezDataBridge.isPhone();
}

bool usesAppleControls(BuildContext context) => defaultTargetPlatform == TargetPlatform.iOS;

bool usesCompactAppleLayout(BuildContext context) => usesAppleControls(context) && !usesIPadLayout(context);

bool usesIPadLayout(BuildContext context) =>
    defaultTargetPlatform == TargetPlatform.iOS && MediaQuery.sizeOf(context).shortestSide >= 600;

/// Keeps the original control, controller, semantics, and tap handlers.
class IPadSurface extends StatelessWidget {
  const IPadSurface({
    super.key,
    required this.child,
    this.maxWidth,
    this.glass = true,
    this.darkGlass = false,
    this.circular = false,
    this.tint,
    this.includeIPhone = false,
    this.glassFillOpacity,
  });
  final Widget child;
  final double? maxWidth;
  final bool glass;
  final bool darkGlass;
  final bool circular;
  final Color? tint;
  final bool includeIPhone;
  final double? glassFillOpacity;

  @override
  Widget build(BuildContext context) {
    if (!usesAppleControls(context) &&
        !(includeIPhone && defaultTargetPlatform == TargetPlatform.iOS)) {
      return child;
    }
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(glass ? 24 : 19);
    final wrappedChild = Material(type: MaterialType.transparency, child: child);
    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow.withValues(alpha: glass ? glassFillOpacity ?? .67 : 1),
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : radius,
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: wrappedChild,
    );
    if (glass) {
      final dark = darkGlass || Theme.of(context).brightness == Brightness.dark;
      final fillAlpha = glassFillOpacity ?? (dark ? 0.34 : 0.62);
      final baseFill = tint ?? (dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF));
      content = ClipRRect(
        borderRadius: circular ? BorderRadius.circular(999) : radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: baseFill.withValues(alpha: fillAlpha),
              shape: circular ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: circular ? null : radius,
              border: Border.all(
                color: Colors.white.withValues(alpha: dark ? 0.16 : 0.64),
                width: 0.6,
              ),
            ),
            child: wrappedChild,
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.center,
      widthFactor: 1, heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth ?? double.infinity),
        child: content,
      ),
    );
  }
}

/// The tab strip and the swipeable page view share one controller.
class IPadPageTabs extends StatelessWidget {
  const IPadPageTabs({super.key, required this.tabs, this.maxWidth = 700});
  final TabBar tabs;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    if (!usesAppleControls(context)) return tabs;
    if (tabs.tabs.every((item) => item is Tab && item.text != null)) {
      final labels = tabs.tabs.cast<Tab>().map((item) => item.text!).toList();
      final controller = tabs.controller ?? DefaultTabController.of(context);
      return AnimatedBuilder(animation: controller, builder: (_, _) =>
        GlassSegmentPicker(labels: labels, index: controller.index, maxWidth: maxWidth,
          onSelect: (index) {
            controller.animateTo(index);
            tabs.onTap?.call(index);
          }));
    }
    final scheme = Theme.of(context).colorScheme;
    return Center(child: IPadSurface(maxWidth: maxWidth, child: TabBar(
      controller: tabs.controller, onTap: tabs.onTap,
      splashFactory: NoSplash.splashFactory,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      tabs: [
        for (final (index, item) in tabs.tabs.indexed)
          Tab(height: 32, child: AnimatedBuilder(
            animation: tabs.controller ?? DefaultTabController.of(context),
            builder: (_, _) {
              final selected = (tabs.controller ?? DefaultTabController.of(context)).index == index;
              final label = Padding(padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Center(child: item is Tab && item.text != null ? Text(item.text!) : item));
              return selected ? IPadSurface(child: label) : label;
            },
          )),
      ],
      isScrollable: true, tabAlignment: TabAlignment.center,
      dividerHeight: 0, padding: const EdgeInsets.all(2),
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: const BoxDecoration(),
      labelColor: scheme.onSurface, unselectedLabelColor: scheme.onSurfaceVariant,
      labelPadding: EdgeInsets.zero,
    )));
  }
}

class IPadGalleryCard extends StatelessWidget {
  const IPadGalleryCard({
    super.key,
    required this.child,
    this.radius = 22,
    this.scrolling = false,
    this.inset = 3,
    this.horizontalMargin = 5,
  });
  final bool scrolling;
  final double inset;
  final double horizontalMargin;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (scrolling) {
      final colors = Theme.of(context).colorScheme;
      return Padding(padding: EdgeInsets.symmetric(horizontal: horizontalMargin, vertical: 5), child: RepaintBoundary(child: DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [colors.surface, colors.surfaceContainerLow.withValues(alpha: .72)]),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 2, offset: Offset(0, 1))]),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: colors.outlineVariant.withValues(alpha: .45)),
          ),
          child: Padding(padding: EdgeInsets.all(inset), child: ClipRRect(
            borderRadius: BorderRadius.circular(inset == 0 ? radius : radius - 4),
            child: child,
          )),
        ))));
    }
    return Padding(
    padding: EdgeInsets.symmetric(horizontal: horizontalMargin, vertical: 5),
    child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius),
      boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 2, offset: Offset(0, 1))]),
      child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: IPadSurface(child: Padding(padding: const EdgeInsets.all(3),
      child: ClipRRect(borderRadius: BorderRadius.circular(radius - 4), child: child))))),
  );
  }
}

class NativeGlassControl extends StatelessWidget {
  const NativeGlassControl({super.key, this.horizontal = false, this.phoneTabs = false, this.prominent = false,
    this.pages, this.segmentWidths, this.tint, required this.index, required this.labels, required this.onSelect});
  final bool horizontal;
  final bool phoneTabs;
  final PageController? pages;
  final bool prominent;
  final List<double>? segmentWidths;
  final Color? tint;
  final int index;
  final List<String> labels;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) {
    final row = horizontal || phoneTabs;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final thumbColor = dark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.white.withValues(alpha: 0.90);
    final children = <Widget>[
      for (var i = 0; i < labels.length; i++)
        Expanded(
          flex: segmentWidths == null ? 1 : math.max(1, segmentWidths![i].round()),
          child: Semantics(
            selected: index == i,
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: ShapeDecoration(
                  shape: const StadiumBorder(),
                  color: index == i ? thumbColor : Colors.transparent,
                  shadows: index == i
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.12),
                            blurRadius: 6,
                            offset: const Offset(0, 1.5),
                          ),
                        ]
                      : const [],
                ),
                child: Text(
                  labels[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: index == i ? FontWeight.w600 : FontWeight.w500,
                    color: index == i ? (tint ?? colors.onSurface) : colors.onSurface.withValues(alpha: 0.82),
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
    final track = Padding(
      padding: const EdgeInsets.all(3),
      child: Flex(
        direction: row ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: IPadSurface(
          glass: true,
          darkGlass: dark,
          includeIPhone: true,
          glassFillOpacity: dark ? 0.24 : 0.30,
          child: track,
        ),
      );
    }
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
      ),
      child: track,
    );
  }
}

class GlassSegmentPicker extends StatelessWidget {
  const GlassSegmentPicker({super.key, required this.labels, required this.index,
    required this.onSelect, this.maxWidth = 700, this.compact = false});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;
  final double maxWidth;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    if (compact) {
      final widths = [for (final label in labels) _compactWidth(context, label)];
      final naturalWidth = widths.fold(6.0, (sum, width) => sum + width);
      return LayoutBuilder(builder: (context, box) {
        final width = box.constrainWidth(math.min(naturalWidth, math.min(box.maxWidth, maxWidth)));
        final largeText = naturalWidth > width;
        final contentWidth = largeText ? math.max(width, naturalWidth) : width;
        final scale = (contentWidth - 6) / (naturalWidth - 6);
        final control = SizedBox(width: contentWidth, height: 44, child: NativeGlassControl(
          horizontal: true, prominent: true, index: index, labels: labels,
          segmentWidths: [for (final value in widths) value * scale], onSelect: onSelect));
        return SizedBox(width: width, child: largeText
            ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: control)
            : control);
      });
    }
    double segmentWidth = 64;
    for (final label in labels) {
      final painter = TextPainter(text: TextSpan(text: label, style: const TextStyle(fontSize: 15)),
        textDirection: Directionality.of(context), textScaler: MediaQuery.textScalerOf(context))..layout();
      segmentWidth = math.max(segmentWidth, painter.width + 36);
      painter.dispose();
    }
    return Center(widthFactor: 1, heightFactor: 1, child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth), child: SingleChildScrollView(
        scrollDirection: Axis.horizontal, child: SizedBox(width: segmentWidth * labels.length + 6,
          height: 44, child: NativeGlassControl(horizontal: true, labels: labels, index: index, onSelect: onSelect)))));
  }
  double _compactWidth(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      textDirection: Directionality.of(context), textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = math.max(38.0, painter.width.ceilToDouble() + 18);
    painter.dispose();
    return width;
  }

}

class GalleryFavoriteButton extends StatelessWidget {
  const GalleryFavoriteButton({super.key, required this.heroTag, required this.child, required this.onPressed, this.backgroundColor});
  final Object heroTag;
  final Color? backgroundColor;
  final Widget child;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    return Hero(
      tag: heroTag,
      child: IPadSurface(
        circular: true,
        includeIPhone: true,
        tint: backgroundColor,
        child: SizedBox.square(
          dimension: 56,
          child: IconButton(iconSize: 27, onPressed: onPressed, icon: child),
        ),
      ),
    );
  }
}

class IPadReadingPage extends StatefulWidget {
  const IPadReadingPage({
    super.key,
    required this.child,
    this.landscapeWidth = 940,
    this.portraitWidth = 940,
    this.landscapeSideInset,
  });
  final double landscapeWidth, portraitWidth;
  final double? landscapeSideInset;
  final Widget child;

  @override
  State<IPadReadingPage> createState() => _IPadReadingPageState();
}

class _IPadReadingPageState extends State<IPadReadingPage> {
  final _scrollables = <ScrollableState, int>{};
  Drag? _marginDrag;

  bool _trackScrollables(Notification notification) {
    final (source, depth) = switch (notification) {
      ScrollMetricsNotification n => (n.context, n.depth),
      ScrollNotification n => (n.context, n.depth),
      _ => (null, 0),
    };
    if (source != null) {
      final scrollable = Scrollable.maybeOf(source, axis: Axis.vertical);
      if (scrollable != null) _scrollables[scrollable] = depth;
    }
    return false;
  }

  void _startDrag(DragStartDetails details) {
    _scrollables.removeWhere((scrollable, _) => !scrollable.mounted);
    final centerX = (context.findRenderObject()! as RenderBox)
        .localToGlobal(Offset(MediaQuery.sizeOf(context).width / 2, 0)).dx;
    final inside = Offset(centerX, details.globalPosition.dy);
    ScrollableState? selected;
    int bestDepth = -1;
    for (final entry in _scrollables.entries) {
      final scrollable = entry.key;
      final box = scrollable.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if (!scrollable.position.hasContentDimensions ||
          !scrollable.position.physics.shouldAcceptUserOffset(scrollable.position)) continue;
      if (entry.value < bestDepth || !(Offset.zero & box.size).contains(box.globalToLocal(inside))) continue;
      selected = scrollable;
      bestDepth = entry.value;
    }
    if (selected != null) {
      _marginDrag = selected.position.drag(details, () => _marginDrag = null);
    }
  }

  Widget _margin() => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onVerticalDragStart: _startDrag,
    onVerticalDragUpdate: (details) => _marginDrag?.update(details),
    onVerticalDragEnd: (details) => _marginDrag?.end(details),
    onVerticalDragCancel: () => _marginDrag?.cancel(),
  );

  @override
  void dispose() {
    _marginDrag?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!usesIPadLayout(context)) return widget.child;
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final sideInset = landscape ? widget.landscapeSideInset : null;
    final maxWidth = landscape ? widget.landscapeWidth : widget.portraitWidth;
    return Scaffold(body: LayoutBuilder(builder: (context, box) {
      const minMargin = 20.0;
      final margin = ((box.maxWidth - maxWidth) / 2).clamp(minMargin, box.maxWidth / 2).toDouble();
      final leftMargin = sideInset == null ? margin : sideInset;
      final rightMargin = sideInset ?? margin;
      return Stack(children: [
        Positioned.fill(left: leftMargin, right: rightMargin, child: NotificationListener<Notification>(
          onNotification: _trackScrollables,
          child: widget.child,
        )),
        if (leftMargin > 0)
          Positioned(left: 0, top: 0, bottom: 0, width: leftMargin, child: _margin()),
        if (rightMargin > 0)
          Positioned(right: 0, top: 0, bottom: 0, width: rightMargin, child: _margin()),
      ]);
    }));
  }
}
