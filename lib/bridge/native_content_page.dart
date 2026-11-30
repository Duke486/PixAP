import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class NativeToolbarAction {
  const NativeToolbarAction(
    this.symbol,
    this.label,
    this.activate, {
    this.alternateLabel,
    this.alternate,
  });
  final String symbol, label;
  final VoidCallback activate;
  final String? alternateLabel;
  final VoidCallback? alternate;
}

class NativeContentPage extends StatefulWidget {
  const NativeContentPage({
    super.key,
    required this.route,
    required this.title,
    required this.child,
    this.actions = const [],
  });
  final String route, title;
  final List<NativeToolbarAction> actions;
  final Widget child;
  @override
  State<NativeContentPage> createState() => _NativeContentPageState();
}

class _NativeContentPageState extends State<NativeContentPage> {
  static const _channel = MethodChannel('pixez/contentChrome');
  static int _sequence = 0;
  final _id = ++_sequence;
  String? _sent;
  late final MethodChannel _events;

  @override
  void initState() {
    super.initState();
    _events = MethodChannel('pixez/contentChrome/$_id');
    _events.setMethodCallHandler((call) async {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (call.method == 'back') {
        await Navigator.of(context).maybePop();
      } else if (call.arguments is int) {
        final index = call.arguments as int;
        if (index < 0 || index >= widget.actions.length) return;
        final item = widget.actions[index];
        if (call.method == 'alternate') {
          item.alternate?.call();
        }
        if (call.method == 'action') {
          item.activate();
        }
      }
    });
  }

  Map<String, Object?>? _pendingSpec;
  bool _pendingClear = false;
  bool _syncScheduled = false;

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      if (_pendingClear) {
        _pendingClear = false;
        _pendingSpec = null;
        _clear();
        return;
      }
      final spec = _pendingSpec;
      _pendingSpec = null;
      if (spec == null) return;
      final configuration = jsonEncode(spec);
      if (_sent != configuration) {
        _sent = configuration;
        _channel.invokeMethod<void>('set', spec);
      }
    });
  }

  void _clear() {
    if (_sent == null) return;
    _sent = null;
    _channel.invokeMethod<void>('clear', _id);
  }

  @override
  Widget build(BuildContext context) {
    if (ModalRoute.isCurrentOf(context) == true) {
      _pendingClear = false;
      _pendingSpec = {
        'id': _id,
        'route': widget.route,
        'title': widget.title,
        'back': MaterialLocalizations.of(context).backButtonTooltip,
        'actions': [
          for (final a in widget.actions)
            {
              'symbol': a.symbol,
              'label': a.label,
              if (a.alternateLabel != null) 'alternate': a.alternateLabel,
            },
        ],
      };
      _scheduleSync();
    } else {
      _pendingSpec = null;
      _pendingClear = true;
      _scheduleSync();
    }
    return Material(child: SafeArea(bottom: false, child: widget.child));
  }

  @override
  void dispose() {
    _clear();
    _events.setMethodCallHandler(null);
    super.dispose();
  }
}
