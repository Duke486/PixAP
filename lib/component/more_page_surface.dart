import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:pixez/component/home_aurora.dart';

/// Share the home canvas across both iPad columns. A pushed phone route
/// supplies its own canvas because the previous route may leave the tree.
class MorePageSurface extends StatelessWidget {
  const MorePageSurface({super.key, required this.child, this.useHomeCanvas = false});
  final Widget child;
  final bool useHomeCanvas;

  static Future<T?> push<T>(BuildContext context, Widget child) =>
      Navigator.of(context).push<T>(defaultTargetPlatform == TargetPlatform.iOS
        ? PageRouteBuilder<T>(opaque: true, allowSnapshotting: false,
          transitionDuration: Duration.zero, reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, __, ___) => MorePageSurface(child: child))
        : MaterialPageRoute<T>(
        allowSnapshotting: false,
        builder: (_) => MorePageSurface(child: Scaffold(body: child)),
      ));

  static bool active(BuildContext context) => defaultTargetPlatform == TargetPlatform.iOS &&
      context.findAncestorWidgetOfExactType<MorePageSurface>() != null;

  static Widget? backButton(BuildContext context) {
    if (!active(context) ||
        ModalRoute.of(context)?.canPop != true) return null;
    return Align(alignment: AlignmentDirectional.centerStart, widthFactor: 1, child: SizedBox.square(dimension: 44, child: IconButton(
      icon: const Icon(CupertinoIcons.back, size: 22),
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: () => Navigator.of(context).maybePop(),
    )));
  }

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.iOS) return child;
    final theme = Theme.of(context);
    final shared = useHomeCanvas ||
        context.findAncestorWidgetOfExactType<MorePageSurface>() != null;
    final content = Theme(data: theme.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: theme.appBarTheme.copyWith(backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent, shadowColor: Colors.transparent,
        elevation: 0, scrolledUnderElevation: 0, centerTitle: true, toolbarHeight: 46,
        titleTextStyle: theme.textTheme.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
    ), child: child);
    if (shared) return content;
    return ColoredBox(color: theme.colorScheme.surface, child: Stack(
      fit: StackFit.expand, children: [const HomeAurora(), content],
    ));
  }
}
