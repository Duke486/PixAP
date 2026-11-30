import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class SettingsRow {
  SettingsRow(this.id, this.title, {this.symbol, this.detail, this.kind = 'action',
    this.value, this.options, this.target, this.change});
  final String id, title, kind;
  final String? detail, symbol, target;
  final Object? value;
  final List<String>? options;
  final FutureOr<void> Function(Object?)? change;
  Map<String, Object?> get wire => {
    'id': id, 'title': title, 'kind': kind, if (detail != null) 'detail': detail,
    if (symbol != null) 'symbol': symbol, if (value != null) 'value': value,
    if (options != null) 'options': options, if (target != null) 'target': target,
  };
}

class SettingsGroup {
  SettingsGroup(this.title, this.rows);
  final String title;
  final List<SettingsRow> rows;
}

class SettingsForm extends StatefulWidget {
  const SettingsForm(this.page, this.title, this.groups, {super.key});
  final String page, title;
  final List<SettingsGroup> groups;
  @override
  State<SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<SettingsForm> {
  static const _ui = MethodChannel('pixez/settings');
  late final MethodChannel _events;
  String? sent;
  Map<String, Object?>? _pendingSpec;
  bool _syncScheduled = false;

  @override
  void initState() {
    super.initState();
    _events = MethodChannel('pixez/settings/${widget.page}');
    _events.setMethodCallHandler((call) async {
      final args = Map<Object?, Object?>.from(call.arguments as Map);
      final group = widget.groups.elementAtOrNull(args['group'] as int);
      final row = group?.rows.where((r) => r.id == args['id']).firstOrNull;
      await row?.change?.call(args['value']);
    });
  }

  void _scheduleSync(Map<String, Object?> spec, String signature) {
    sent = signature;
    _pendingSpec = spec;
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      final payload = _pendingSpec;
      _pendingSpec = null;
      if (payload != null) {
        _ui.invokeMethod<void>('update', payload);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final spec = {'page': widget.page, 'title': widget.title, 'groups': [
      for (final g in widget.groups) {'title': g.title, 'rows': [for (final r in g.rows) r.wire]},
    ]};
    final signature = jsonEncode(spec);
    if (signature != sent) {
      _scheduleSync(spec, signature);
    }
    return const SizedBox.shrink();
  }
  @override
  void dispose() {
    _events.setMethodCallHandler(null);
    super.dispose();
  }
}
