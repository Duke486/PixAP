import 'dart:io';

import 'package:flutter/cupertino.dart' as Apple;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/page/hello/hello_page.dart' show IPadReadingPage;
import 'package:pixez/page/search/result/painter/search_result_painter_page.dart';
import 'package:pixez/page/search/result_illust_list.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class _NativeSearchResultChrome {
  static const MethodChannel _channel =
      MethodChannel('pixez/searchResultChrome');
  static int _nextId = 1;
  static bool _installed = false;
  static final Map<int, Future<dynamic> Function(MethodCall)> _handlers = {};

  static int register(Future<dynamic> Function(MethodCall) handler) {
    if (!_installed && Platform.isIOS) {
      _installed = true;
      _channel.setMethodCallHandler(_dispatch);
    }
    final id = _nextId++;
    _handlers[id] = handler;
    return id;
  }

  static void unregister(int id) {
    _handlers.remove(id);
    if (Platform.isIOS) {
      _channel.invokeMethod<void>('clear', id);
    }
  }

  static void hide(int id) {
    if (Platform.isIOS) {
      _channel.invokeMethod<void>('hide', id);
    }
  }

  static void update(Map<String, Object?> payload) {
    if (Platform.isIOS) {
      _channel.invokeMethod<void>('update', payload);
    }
  }

  static Future<dynamic> _dispatch(MethodCall call) async {
    final args = call.arguments;
    if (args is Map && args['sessionId'] is int) {
      final handler = _handlers[args['sessionId'] as int];
      if (handler != null) {
        return handler(call);
      }
    }
    return null;
  }
}

class ResultPage extends StatefulWidget {
  final String word;
  final String translatedName;

  const ResultPage({Key? key, required this.word, this.translatedName = ''})
      : super(key: key);

  @override
  _ResultPageState createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage>
    with SingleTickerProviderStateMixin, RouteAware {
  late final TabController _tabController;
  late final SearchFilterState _filterState;
  late final int _sessionId;
  int _tabIndex = 0;
  bool _routeVisible = true;
  bool _syncScheduled = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(_onTabControllerChanged);
    _filterState = SearchFilterState();
    _filterState.addListener(_scheduleChromeSync);
    _filterState.loadSavedPreferences();
    _sessionId = _NativeSearchResultChrome.register(_handleNativeCall);

    tagHistoryStore.insert(
      TagsPersist(name: widget.word, translatedName: widget.translatedName),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) {
      routeObserver.subscribe(this, route);
    }
    _scheduleChromeSync();
  }

  @override
  void didPush() {
    _routeVisible = true;
    _scheduleChromeSync();
  }

  @override
  void didPopNext() {
    _routeVisible = true;
    _scheduleChromeSync();
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    _NativeSearchResultChrome.hide(_sessionId);
  }

  @override
  void didPop() {
    _routeVisible = false;
    _NativeSearchResultChrome.hide(_sessionId);
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _NativeSearchResultChrome.unregister(_sessionId);
    _filterState.removeListener(_scheduleChromeSync);
    _filterState.dispose();
    _tabController.removeListener(_onTabControllerChanged);
    _tabController.dispose();
    super.dispose();
  }

  void _onTabControllerChanged() {
    if (_tabController.index != _tabIndex) {
      setState(() {
        _tabIndex = _tabController.index;
      });
      _scheduleChromeSync();
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (!mounted) return null;
    switch (call.method) {
      case 'back':
        Navigator.of(context).maybePop();
        break;
      case 'editQuery':
        _openQueryEditor(context);
        break;
      case 'selectTab':
        final args = call.arguments;
        final next = args is Map && args['index'] is int ? args['index'] as int : 0;
        if (next == _tabIndex) {
          topStore.setTop('401');
        } else {
          setState(() => _tabIndex = next);
          _tabController.animateTo(next);
          _scheduleChromeSync();
        }
        break;
      case 'applyFilters':
        final args = call.arguments;
        if (args is Map) {
          _filterState.applyNativeChanges(args);
        }
        break;
      case 'popularPreview':
        _filterState.triggerPopularPreview();
        break;
      case 'resetFilters':
        _filterState.resetAll();
        break;
    }
    return null;
  }

  void _scheduleChromeSync() {
    if (!Platform.isIOS || !_routeVisible || _syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted || !_routeVisible) return;
      final payload = _filterState.toNativePayload(
        context: context,
        sessionId: _sessionId,
        word: widget.word,
        tabIndex: _tabIndex,
      );
      _NativeSearchResultChrome.update(payload);
    });
  }

  void _openQueryEditor(BuildContext context) {
    HapticUtil.selectionClick();
    Navigator.of(context).push(
      Apple.CupertinoPageRoute<void>(
        builder: (_) => SearchSuggestionPage(preword: widget.word),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groupedBg =
        Apple.CupertinoColors.systemGroupedBackground.resolveFrom(context);
    final topSafe = MediaQuery.paddingOf(context).top;

    if (Platform.isIOS) {
      _scheduleChromeSync();
      // Full-bleed edge-to-edge list so artwork cards scroll transparently behind
      // the native iOS 27 Liquid Glass header and filter pills.
      return IPadReadingPage(
        child: Scaffold(
          backgroundColor: groupedBg,
          body: TabBarView(
            controller: _tabController,
            children: [
              ResultIllustList(
                word: widget.word,
                filterState: _filterState,
                topInset: topSafe + 104,
              ),
              SearchResultPainterPage(
                word: widget.word,
                topInset: topSafe + 58,
              ),
            ],
          ),
        ),
      );
    }

    final pillFill =
        Apple.CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final secondaryText =
        Apple.CupertinoColors.secondaryLabel.resolveFrom(context);
    final s = I18n.of(context);

    return IPadReadingPage(
      child: Scaffold(
        backgroundColor: groupedBg,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: const Icon(Apple.CupertinoIcons.back, size: 22),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _openQueryEditor(context),
                        child: Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: pillFill,
                            borderRadius: BorderRadius.circular(19),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Apple.CupertinoIcons.search,
                                size: 16,
                                color: secondaryText,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  widget.word,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 124,
                      height: 38,
                      child: AnimatedBuilder(
                        animation: _tabController,
                        builder: (context, _) => GlassSegmentPicker(
                          compact: true,
                          maxWidth: 124,
                          labels: [s.illust, s.painter],
                          index: _tabController.index,
                          onSelect: (i) {
                            HapticUtil.selectionClick();
                            if (i == _tabIndex) {
                              topStore.setTop('401');
                            }
                            _tabIndex = i;
                            _tabController.animateTo(i);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    ResultIllustList(
                      word: widget.word,
                      filterState: _filterState,
                    ),
                    SearchResultPainterPage(word: widget.word),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
