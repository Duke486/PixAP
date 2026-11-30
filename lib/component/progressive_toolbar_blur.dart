import 'package:material_ui/material_ui.dart';

class ProgressiveToolbarBlur extends StatelessWidget {
  const ProgressiveToolbarBlur({super.key});

  @override
  Widget build(BuildContext context) =>
      const ToolbarEdgeShade(direction: AxisDirection.down);
}

/// Surface edge for toolbars that still render inside Flutter.
class ToolbarEdgeShade extends StatelessWidget {
  const ToolbarEdgeShade({super.key, required this.direction});
  final AxisDirection direction;

  @override
  Widget build(BuildContext context) {
    final start = switch (direction) {
      AxisDirection.down => Alignment.topCenter,
      AxisDirection.right => Alignment.centerLeft,
      AxisDirection.left => Alignment.centerRight,
      AxisDirection.up => Alignment.bottomCenter,
    };
    final surface = Theme.of(context).scaffoldBackgroundColor;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: start,
            end: -start,
            colors: [
              surface.withValues(alpha: .85),
              surface.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}
