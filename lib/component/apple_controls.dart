import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoIcons, CupertinoSlider, CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/bridge/native_feedback.dart';

bool get usesNativeFormControls => defaultTargetPlatform == TargetPlatform.iOS;

IconData _icon(String? symbol) => switch (symbol) {
  'calendar' => CupertinoIcons.calendar,
  'line.3.horizontal.decrease' => CupertinoIcons.slider_horizontal_3,
  'square.and.arrow.up' => CupertinoIcons.share,
  'photo' => CupertinoIcons.photo,
  'arrow.right' => CupertinoIcons.arrow_right,
  'checkmark' => CupertinoIcons.check_mark,
  'star' || 'star.fill' => CupertinoIcons.star,
  _ => CupertinoIcons.ellipsis,
};

class AppleMenuButton extends StatelessWidget {
  const AppleMenuButton(this.parameters, this.onChange, {super.key});
  final Map<String, Object?> parameters;
  final ValueChanged<int> onChange;

  @override
  Widget build(BuildContext context) {
    final labels = parameters['labels'] as List<String>;
    final index = parameters['index'] as int? ?? -1;
    final symbol = parameters['symbol'] as String?;
    final title = parameters['label'] as String? ?? '';
    return Semantics(label: title, button: true, child: CupertinoButton(
      padding: EdgeInsets.symmetric(horizontal: symbol == null ? 12 : 0),
      onPressed: () async {
        final box = context.findRenderObject() as RenderBox;
        final center = box.localToGlobal(box.size.center(Offset.zero));
        final selected = await NativeFeedback.channel.invokeMethod<int>('menu', {
          ...parameters, 'x': center.dx, 'y': center.dy,
        });
        if (selected != null && context.mounted) onChange(selected);
      },
      child: symbol == null ? Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: Text(index >= 0 && index < labels.length ? labels[index] : title)),
        const Icon(CupertinoIcons.chevron_down, size: 13),
      ]) : Icon(_icon(symbol), color: parameters['active'] == true ? Theme.of(context).colorScheme.primary : null),
    ));
  }
}

Widget glassSwitch(Switch control, {String? label}) => usesNativeFormControls
    ? Semantics(label: label, child: CupertinoSwitch(value: control.value, onChanged: control.onChanged))
    : control;
Widget glassSwitchTile(SwitchListTile tile) {
  if (!usesNativeFormControls) return tile;
  return ListTile(
    title: tile.title,
    subtitle: tile.subtitle,
    leading: tile.secondary,
    enabled: tile.onChanged != null,
    onTap: tile.onChanged == null ? null : () => tile.onChanged!(!tile.value),
    trailing: glassSwitch(
      Switch(value: tile.value, onChanged: tile.onChanged),
      label: tile.title is Text ? (tile.title as Text).data : null,
    ),
  );
}

Widget glassSlider(Slider control, {String? label}) {
  if (!usesNativeFormControls) return control;
  return Semantics(label: label, child: CupertinoSlider(value: control.value, min: control.min,
      max: control.max, divisions: control.divisions, onChanged: control.onChanged, onChangeEnd: control.onChangeEnd));
}

class GlassChoice extends StatelessWidget {
  const GlassChoice({
    super.key,
    required this.labels,
    required this.index,
    required this.onSelect,
    this.symbol, this.accessibilityLabel,
    this.active = false, this.glass = false, this.fixedOrder = false,
  });
  final List<String> labels;
  final int index;
  final String? symbol;
  final String? accessibilityLabel;
  final bool active;
  final bool glass;
  final bool fixedOrder;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final text = index >= 0 && index < labels.length ? labels[index] : '';
    return AppleMenuButton({
      'labels': labels, 'index': index, 'symbol': symbol, 'active': active,
      'fixedOrder': fixedOrder, 'label': accessibilityLabel ?? text,
    }, onSelect);
  }
}

Widget glassPopup<T>(
  BuildContext context,
  PopupMenuButton<T> menu,
  String symbol, {
  bool active = false, bool glass = false, String? label,
}) {
  if (!usesNativeFormControls) return menu;
  final items = menu.itemBuilder(context).cast<PopupMenuItem<T>>();
  return GlassChoice(
    labels: [for (final item in items) (item.child as Text).data!],
    index: items.indexWhere(
      (item) => menu.initialValue != null && item.value == menu.initialValue,
    ),
    symbol: symbol, accessibilityLabel: label,
    active: active, glass: glass,
    onSelect: (index) {
      final item = items[index];
      item.onTap?.call();
      if (item.value != null) menu.onSelected?.call(item.value as T);
    },
  );
}

/// An inset group shared by the settings pages.
class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key, required this.child, this.margin});
  final Widget child;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    if (!usesNativeFormControls) return Card(margin: margin, child: child);
    return Padding(
      padding: margin ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

class GlassActionButton extends StatelessWidget {
  const GlassActionButton({super.key, required this.label, required this.onPressed,
    this.prominent = false, this.compact = false, this.symbol});
  final String label;
  final VoidCallback? onPressed;
  final bool prominent;
  final bool compact;
  final String? symbol;

  @override
  Widget build(BuildContext context) {
    if (!usesNativeFormControls) {
      return prominent
          ? FilledButton(onPressed: onPressed, child: Text(label))
          : TextButton(onPressed: onPressed, child: Text(label));
    }
    final child = Row(mainAxisSize: MainAxisSize.min, children: [
      if (symbol != null) ...[Icon(_icon(symbol)), const SizedBox(width: 6)],
      Flexible(child: Text(label)),
    ]);
    if (prominent) return CupertinoButton.filled(onPressed: onPressed, child: child);
    return CupertinoButton(padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16), onPressed: onPressed, child: child);
  }
}
