import 'package:pixez/bridge/pixez_data_bridge.dart';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, listEquals, Factory;
import 'package:flutter/gestures.dart';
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
    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow.withValues(alpha: glass ? glassFillOpacity ?? .67 : 1),
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : radius,
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: child,
    );
    if (glass) {
      content = Stack(
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: UiKitView(viewType: 'pixez/glassSurface', creationParams: {'dark': darkGlass, 'circular': circular, if (tint != null || glassFillOpacity != null) 'tint': (tint ?? colors.surface.withValues(alpha: glassFillOpacity!)).toARGB32()}, creationParamsCodec: const StandardMessageCodec()),
              ),
            ),
          ),
          child,
        ],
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

class NativeGlassControl extends StatefulWidget {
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
  State<NativeGlassControl> createState() => NativeGlassControlState();
}

class NativeGlassControlState extends State<NativeGlassControl> {
  MethodChannel? channel;
  Map<String, Object> get args => {
    'horizontal': widget.horizontal, if (widget.phoneTabs) 'phoneTabs': true, 'prominent': widget.prominent,
    'index': widget.index, 'labels': widget.labels,
    if (widget.segmentWidths != null) 'widths': widget.segmentWidths!,
    if (widget.tint != null) 'tint': widget.tint!.toARGB32(),
  };
  void _sendPage() {
    final pages = widget.pages;
    if (pages == null || pages.positions.length != 1 || !pages.position.hasContentDimensions) return;
    // A programmatic jump is handled by the native tab selection animation.
    final value = pages.page;
    if (value == null) return;
    if (value != value.roundToDouble()) {
      _trackingPage = true;
    } else if (!_trackingPage) {
      return;
    } else {
      _trackingPage = false;
    }
    channel?.invokeMethod<void>('page', value);
  }

  bool _trackingPage = false;
  @override
  void initState() {
    super.initState();
    widget.pages?.addListener(_sendPage);
  }

  @override
  void didUpdateWidget(NativeGlassControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pages != widget.pages) {
      oldWidget.pages?.removeListener(_sendPage);
      widget.pages?.addListener(_sendPage);
    }
    if (oldWidget.index != widget.index || !listEquals(oldWidget.labels, widget.labels) ||
        !listEquals(oldWidget.segmentWidths, widget.segmentWidths) ||
        oldWidget.tint != widget.tint ||
        oldWidget.phoneTabs != widget.phoneTabs || oldWidget.prominent != widget.prominent) {
      channel?.invokeMethod<void>('update', args);
    }
  }
  @override
  void dispose() {
    widget.pages?.removeListener(_sendPage);
    channel?.setMethodCallHandler(null);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => UiKitView(
    viewType: 'pixez/glassRail',
    gestureRecognizers: widget.pages == null ? const {} : {
      Factory<OneSequenceGestureRecognizer>(() => widget.phoneTabs
          ? HorizontalDragGestureRecognizer() : VerticalDragGestureRecognizer()),
    },
    creationParams: args,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: (id) {
      if (!mounted) return;
      channel = MethodChannel('pixez/glassRail/$id');
      channel!.setMethodCallHandler((call) async {
        if (call.method == 'select') widget.onSelect(call.arguments as int);
      });
      channel!.invokeMethod<void>('update', args);
      _sendPage();
    },
  );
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
        final largeText = MediaQuery.textScalerOf(context).scale(14) > 17;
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
    if (!usesAppleControls(context)) return FloatingActionButton(heroTag: heroTag, backgroundColor: backgroundColor, onPressed: onPressed, child: child);
    return Hero(tag: heroTag, child: IPadSurface(circular: true, child: SizedBox.square(dimension: 56,
      child: IconButton(iconSize: 27, onPressed: onPressed, icon: child))));
  }
}
