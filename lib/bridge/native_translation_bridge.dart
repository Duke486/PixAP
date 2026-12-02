import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Thin Dart facade over the pure Swift `TranslationService` (`pixez/translation`),
/// enabling QuickView and Search Results Flutter cards to share the exact same
/// Keychain key, SQLite cache, 20-way concurrency pool, Japanese-locale disable rule,
/// and instant Settings toggle broadcast.
class NativeTranslationBridge {
  static const MethodChannel _channel = MethodChannel('pixez/translation');
  static bool _installed = false;
  static int _tokenSeq = 1;

  /// Increments whenever native Settings toggles AI translation ON/OFF, clears cache,
  /// or changes app language, so mounted Flutter cards update instantaneously.
  static final ValueNotifier<int> stateVersion = ValueNotifier<int>(0);

  static void ensureInitialized() {
    if (!Platform.isIOS || _installed) return;
    _installed = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'stateChanged') {
        stateVersion.value += 1;
      }
      return null;
    });
  }

  static String nextToken() => 'fl_${_tokenSeq++}';

  static Future<({String text, bool fromCache})?> translate({
    required String text,
    required String token,
    List<String> tags = const [],
    bool isR18 = false,
    int debounceMs = 180,
    int priority = 2,
  }) async {
    if (!Platform.isIOS) return null;
    ensureInitialized();
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('translate', {
        'text': trimmed,
        'token': token,
        'tags': tags,
        'isR18': isR18,
        'debounceMs': debounceMs,
        'priority': priority,
      });
      if (raw is Map && raw['text'] is String) {
        final out = (raw['text'] as String).trim();
        if (out.isNotEmpty) {
          return (text: out, fromCache: raw['fromCache'] == true);
        }
      }
    } catch (_) {
      // Quietly fall back to original text if channel unavailable.
    }
    return null;
  }

  static void cancel(String? token) {
    if (!Platform.isIOS || token == null || token.isEmpty) return;
    _channel.invokeMethod<void>('cancel', token).catchError((_) {});
  }
}

/// Drop-in text widget for remaining Flutter cards (QuickView, Search Results, Watchlist)
/// backed directly by the pure Swift `TranslationService` engine with offscreen cancel,
/// instant Settings toggle refresh, and soft fade reveal.
class NativeTranslatedText extends StatefulWidget {
  final String text;
  final List<String> tags;
  final bool isR18;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final int debounceMs;

  const NativeTranslatedText(
    this.text, {
    super.key,
    this.tags = const [],
    this.isR18 = false,
    this.maxLines,
    this.overflow,
    this.style,
    this.strutStyle,
    this.debounceMs = 180,
  });

  @override
  State<NativeTranslatedText> createState() => _NativeTranslatedTextState();
}

class _NativeTranslatedTextState extends State<NativeTranslatedText> {
  String? _translated;
  String? _activeToken;
  bool _animateNext = false;

  @override
  void initState() {
    super.initState();
    NativeTranslationBridge.ensureInitialized();
    NativeTranslationBridge.stateVersion.addListener(_onStateChanged);
    _requestTranslation();
  }

  @override
  void didUpdateWidget(covariant NativeTranslatedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _translated = null;
      _animateNext = false;
      _requestTranslation();
    }
  }

  @override
  void dispose() {
    NativeTranslationBridge.stateVersion.removeListener(_onStateChanged);
    NativeTranslationBridge.cancel(_activeToken);
    _activeToken = null;
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(() {
      _translated = null;
      _animateNext = false;
    });
    _requestTranslation();
  }

  void _requestTranslation() {
    NativeTranslationBridge.cancel(_activeToken);
    _activeToken = null;
    if (!Platform.isIOS || widget.text.trim().isEmpty) return;
    final token = NativeTranslationBridge.nextToken();
    _activeToken = token;
    final requestedText = widget.text;
    NativeTranslationBridge.translate(
      text: requestedText,
      token: token,
      tags: widget.tags,
      isR18: widget.isR18,
      debounceMs: widget.debounceMs,
    ).then((res) {
      if (!mounted || _activeToken != token || widget.text != requestedText) return;
      _activeToken = null;
      if (res != null && res.text != requestedText) {
        setState(() {
          _translated = res.text;
          _animateNext = !res.fromCache;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final display = _translated ?? widget.text;
    final child = Text(
      display,
      key: ValueKey<String>(display),
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      style: widget.style,
      strutStyle: widget.strutStyle,
    );
    if (!_animateNext) return child;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.centerLeft,
        children: [
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      child: child,
    );
  }
}
