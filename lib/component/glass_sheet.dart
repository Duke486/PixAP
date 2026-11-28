import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/ipad_surface.dart';

/// Keeps the sheet content, navigator result and gestures while letting the
/// presenting page show through one native glass surface.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool? showDragHandle,
  bool useRootNavigator = false,
  bool useSafeArea = false,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
}) {
  final apple = usesAppleControls(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useRootNavigator: useRootNavigator,
    useSafeArea: useSafeArea,
    showDragHandle: apple ? false : showDragHandle,
    shape: apple ? null : shape,
    backgroundColor: apple ? Colors.transparent : null,
    elevation: apple ? 0 : null,
    clipBehavior: apple ? Clip.none : clipBehavior,
    constraints: constraints,
    builder: (sheet) {
      if (!apple) return builder(sheet);
      return SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(8, 0, 8, 4),
        child: GlassPanel(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showDragHandle == true)
                ExcludeSemantics(
                  child: Container(
                    width: 36,
                    height: 5,
                    margin: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        sheet,
                      ).colorScheme.onSurfaceVariant.withValues(alpha: .45),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              Flexible(child: Builder(builder: builder)),
            ],
          ),
        ),
      );
    },
  );
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: IPadSurface(
        includeIPhone: true,
        darkGlass: theme.brightness == Brightness.dark,
        glassFillOpacity: .08,
        child: Material(
          type: MaterialType.transparency,
          child: Theme(
            data: theme.copyWith(
              scaffoldBackgroundColor: Colors.transparent,
              appBarTheme: theme.appBarTheme.copyWith(
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class GlassChoiceDialog extends StatelessWidget {
  const GlassChoiceDialog({super.key, this.title, required this.children});
  final Widget? title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    if (!usesAppleControls(context))
      return SimpleDialog(title: title, children: children);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: GlassPanel(
        child: SingleChildScrollView(
          child: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                    child: title,
                  ),
                ...children,
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
