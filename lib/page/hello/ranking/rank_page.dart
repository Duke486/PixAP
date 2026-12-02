import 'package:flutter/cupertino.dart' as Apple;
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoIcons;
import 'package:pixez/page/hello/ranking/rank_date_picker.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/bridge/native_feed_bridge.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/component/progressive_toolbar_blur.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/ban_illust_id.dart';
import 'package:pixez/models/ban_tag.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/hello/ranking/rank_store.dart';
import 'package:pixez/page/hello/ranking/ranking_mode/rank_mode_page.dart';
import 'package:pixez/page/picture/artwork_edge_back.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/picture/picture_list_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class RankPage extends StatefulWidget {
  RankPage({Key? key});

  @override
  _RankPageState createState() => _RankPageState();
}

class _RankPageState extends State<RankPage>
    with AutomaticKeepAliveClientMixin {
  late RankStore rankStore;
  final modeList = [
    "day",
    "day_male",
    "day_female",
    "week_original",
    "week_rookie",
    "week",
    "month",
    "day_ai",
    "day_r18_ai",
    "day_r18",
    "week_r18",
    "week_r18g",
  ];
  var boolList = Map<int, bool>();
  late DateTime nowDate;
  late StreamSubscription<String> subscription;
  String? dateTime;
  TabController? _tabs;
  TabController? _observedTabs;
  int _activeIndex = 0;

  /// Mirrors the active ranking mode for the native iOS feed.
  ///
  /// The Flutter [TabBarView] keeps its own stores; this one only exists so the
  /// native `RankingViewController` can render the same ranking with a liquid
  /// glass header and the 120Hz waterfall layout.
  LightingStore? _nativeStore;
  String? _nativeMode;
  String? _nativeDate;
  bool _nativeStoreSetupScheduled = false;
  bool _nativeUpdateScheduled = false;
  String? _nativeLastSignature;
  String? _nativePendingSignature;
  Map<String, Object?>? _nativePendingPayload;

  @override
  void dispose() {
    subscription.cancel();
    _observedTabs?.removeListener(_handleTabsChanged);
    _nativeStore?.dispose();
    if (NativeFeedBridge.supported) {
      NativeFeedBridge.rankingChannel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  @override
  void initState() {
    nowDate = DateTime.now();
    rankStore = RankStore()..init();
    int i = 0;
    modeList.forEach((element) {
      boolList[i] = false;
      i++;
    });
    super.initState();
    if (NativeFeedBridge.supported) {
      NativeFeedBridge.rankingChannel.setMethodCallHandler(_handleNativeCall);
    }
    subscription = topStore.topStream.listen((event) {
      if (event == "200") {
        topStore.setTop((201 + (_tabs?.index ?? 0)).toString());
        _invokeNative('scrollToTop');
      }
    });
  }

  String toRequestDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  DateTime nowDateTime = DateTime.now();
  int tapCount = 0;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final strings = I18n.of(context);
    final rankListMean = strings.mode_list.split(' ');
    final labels = [
      for (final (i, mode) in modeList.indexed)
        switch (mode) {
          'day_r18_ai' => '🆁18 AI',
          'day_r18' => '🆁18',
          'week_r18' => '🆁18 ${strings.rank_weekly}',
          'week_r18g' => '🆁18 ${strings.rank_grotesque}',
          _ => rankListMean[i],
        },
    ];
    return Observer(
      builder: (_) {
        final modes = rankStore.modeList.toList();
        if (rankStore.inChoice || modes.isEmpty) {
          _tabs = null;
          _detachTabs();
          _nativeLastSignature = null;
          _activeIndex = 0;
          return _buildChoicePage(context, labels);
        }
        final titles = [
          for (final mode in modes) labels[modeList.indexOf(mode)],
        ];
        if (NativeFeedBridge.supported) {
          _syncNativeFeed(context, modes, titles);
        }
        final showToolbar = !fullScreenStore.fullscreen;
        return DefaultTabController(
          length: modes.length,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final controller = DefaultTabController.of(context);
              _observeTabs(controller);
              final tablet = usesAppleControls(context);
              final media = MediaQuery.of(context);
              final scheme = Theme.of(context).colorScheme;
              final reselectStyle = Theme.of(context).textTheme.labelLarge;
              final reselectPainter = TextPainter(
                text: TextSpan(
                  text: strings.rank_reselect,
                  style: reselectStyle,
                ),
                textDirection: Directionality.of(context),
                textScaler: media.textScaler,
              )..layout();
              final reselectWidth = math.max(
                kMinInteractiveDimension,
                reselectPainter.width.ceilToDouble() + 16,
              );
              reselectPainter.dispose();
              const iconButtonCount = 1;
              final actions = [
                SizedBox(
                  width: reselectWidth,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: reselectStyle,
                    ),
                    onPressed: () {
                      setState(() => boolList = {for (final (i, mode) in modeList.indexed) i: modes.contains(mode)});
                      rankStore.setInChoice(true);
                    },
                    child: Text(strings.rank_reselect),
                  ),
                ),
                SizedBox(
                  width: kMinInteractiveDimension,
                  child: IconButton(
                    icon: const Icon(Apple.CupertinoIcons.calendar),
                    onPressed: () => _showTimePicker(context),
                  ),
                ),
              ];
              const outerInset = 8.0;
              const trackInset = 4.0;
              const spacing = 2.0;
              const labelPadding = 12.0;
              final labelStyle = Theme.of(context).textTheme.labelLarge!
                  .copyWith(fontSize: 14, fontWeight: FontWeight.w600);
              // Measure against the same width and spacing used by the Wrap so
              // the artwork starts below the last row on narrow screens.
              final width = math.max(
                1.0,
                constraints.maxWidth -
                    media.padding.horizontal -
                    iconButtonCount * kMinInteractiveDimension -
                    reselectWidth -
                    outerInset -
                    trackInset * 2,
              );
              var rowHeight = 36.0;
              var rowWidth = 0.0;
              final rows = <List<int>>[[]];
              final widths = <double>[];
              for (final title in titles) {
                final painter = TextPainter(
                  text: TextSpan(text: title, style: labelStyle),
                  textDirection: Directionality.of(context),
                  textScaler: media.textScaler,
                )..layout();
                final labelWidth = painter.width.ceilToDouble() + labelPadding * 2;
                rowHeight = math.max(
                  rowHeight,
                  painter.height.ceilToDouble() + 8,
                );
                painter.dispose();
                if (!usesAppleControls(context) && rowWidth > 0 && rowWidth + spacing + labelWidth > width) {
                  rows.add([]);
                  rowWidth = 0;
                }
                rows.last.add(widths.length);
                widths.add(labelWidth);
                rowWidth += (rowWidth > 0 ? spacing : 0) + labelWidth;
              }
              final toolbarHeight = math.max(
                kToolbarHeight,
                rows.length * rowHeight +
                    (rows.length - 1) * spacing +
                    trackInset * 4,
              );
              final top = showToolbar ? media.padding.top + toolbarHeight : 0.0;
              final picker = DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: .035),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(trackInset),
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, _) => Wrap(
                      alignment: WrapAlignment.center,
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (final (i, title) in titles.indexed)
                          Semantics(
                            selected: i == controller.index,
                            child: SizedBox(
                              width: widths[i],
                              height: rowHeight,
                              child: TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.standard,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: labelPadding,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  foregroundColor: scheme.onSurface,
                                  backgroundColor: i == controller.index
                                      ? scheme.onSurface.withValues(alpha: .08)
                                      : Colors.transparent,
                                ),
                                onPressed: () {
                                  HapticUtil.selectionClick();
                                  controller.animateTo(i);
                                },
                                child: Text(
                                  title,
                                  textAlign: TextAlign.center,
                                  style: labelStyle.copyWith(
                                    color: i == controller.index
                                        ? scheme.onSurface
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
              final nativePicker = AnimatedBuilder(
                animation: controller,
                builder: (context, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: spacing,
                  children: [
                    for (final row in rows)
                      SizedBox(
                        width: 6 + row.fold(0.0, (sum, i) => sum + widths[i]),
                        height: rowHeight,
                        child: NativeGlassControl(
                          horizontal: true,
                          prominent: true,
                          labels: [for (final i in row) titles[i]],
                          segmentWidths: [for (final i in row) widths[i]],
                          index: row.indexOf(controller.index),
                          onSelect: (i) {
                            HapticUtil.selectionClick();
                            controller.animateTo(row[i]);
                          },
                        ),
                      ),
                  ],
                ),
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: tablet ? 0 : top),
                    child: TabBarView(
                      physics: usesAppleControls(context) ? null : const NeverScrollableScrollPhysics(),
                      children: [
                        for (final (i, mode) in modes.indexed)
                          RankModePage(
                            key: ValueKey((mode, dateTime)),
                            date: dateTime,
                            mode: mode,
                            index: i,
                            topInset: tablet ? top : 0,
                          ),
                      ],
                    ),
                  ),
                  if (showToolbar)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: top,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (tablet)
                            const ProgressiveToolbarBlur()
                          else
                            ColoredBox(color: scheme.surface),
                          SafeArea(
                            bottom: false,
                            child: Material(
                              type: MaterialType.transparency,
                              child: Padding(
                                padding: EdgeInsets.only(
                                  right: isIPhone ? 8 : 0,
                                  left: outerInset,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Center(
                                        child: usesAppleControls(context)
                                            ? _PhoneRankStrip(
                                                contentWidth: 6 + widths.fold<double>(0, (sum, w) => sum + w),
                                                child: nativePicker,
                                              )
                                            : tablet ? nativePicker : picker,
                                      ),
                                    ),
                                    ...actions,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildChoicePage(BuildContext context, List<String> labels) {
    final strings = I18n.of(context);
    Future<void> save() async {
      await rankStore.saveChange(boolList);
      rankStore.inChoice = false;
    }

    if (usesAppleControls(context)) {
      final colors = Theme.of(context).colorScheme;
      Widget choices(Iterable<(int,String)> entries) => Wrap(spacing: 8, runSpacing: 10, children: [for (final (i,label) in entries)
              Semantics(selected: boolList[i] == true, child: CupertinoButton(
                key: ValueKey(modeList[i]), borderRadius: BorderRadius.circular(24),
                color: boolList[i] == true ? colors.primary : colors.surfaceContainerHigh,
                minimumSize: const Size(44,44), padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: () => setState(() => boolList[i] = boolList[i] != true),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(boolList[i] == true ? CupertinoIcons.checkmark : CupertinoIcons.plus, size: 15,
                    color: boolList[i] == true ? colors.onPrimary : colors.onSurfaceVariant),
                  const SizedBox(width: 6), Text(label,style: TextStyle(fontSize:16,
                    color: boolList[i] == true ? colors.onPrimary : colors.onSurface)),
                ])))]);
      return Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(forceMaterialTransparency: true,
        automaticallyImplyLeading: false, centerTitle: true, title: Text(strings.choice_you_like),
        leading: rankStore.modeList.isEmpty ? null : IconButton(tooltip: strings.cancel, icon: const Icon(CupertinoIcons.xmark),
          onPressed: () => rankStore.setInChoice(false))),
        body: SafeArea(top: false, child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720), child: ListView(padding: const EdgeInsets.fromLTRB(16,16,16,32), children: [
            for (final restricted in [false, true]) ...[
              Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 10), child: Semantics(header: true,
                child: Text(restricted ? 'R-18' : strings.standard_rankings, style: Theme.of(context).textTheme.titleMedium))),
              choices(labels.indexed.where((e) => modeList[e.$1].contains('r18') == restricted)),
              const SizedBox(height: 12),
            ],
            const SizedBox(height:24),
            Center(child: IPadSurface(child: TextButton(onPressed: boolList.containsValue(true) ? save : null,
              child: Padding(padding: const EdgeInsets.symmetric(horizontal:20),child: Text(strings.save))))),
          ])))));
    }
    return Column(
      children: [
        AppBar(elevation: 0, title: Text(strings.choice_you_like)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
            children: [
              Wrap(
                spacing: 4,
                children: [
                  for (final (i, label) in labels.indexed)
                    FilterChip(
                      label: Text(label), selected: boolList[i] ?? false,
                      onSelected: (selected) => setState(() => boolList[i] = selected),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Center(
                child: FilledButton.tonal(
                        onPressed: save,
                        child: Text(strings.save),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  bool _pickingDate = false;

  Future<void> _showTimePicker(BuildContext context) async {
    if (_pickingDate) return;
    final today = DateUtils.dateOnly(DateTime.now());
    final earliest = DateTime(2007, 8);
    final initial = DateUtils.dateOnly(nowDateTime);
    final DateTime? date;
    _pickingDate = true;
    try {
      date = await pickRankDate(context, earliest, today, initial);
    } finally {
      _pickingDate = false;
    }
    if (date != null && mounted) {
      nowDateTime = date;
      final requestDate = toRequestDate(date);
      setState(() => dateTime = requestDate);
    }
  }

  // MARK: - Native iOS ranking feed

  void _invokeNative(String method, [Object? arguments]) {
    if (!mounted || !NativeFeedBridge.supported) return;
    unawaited(
      NativeFeedBridge.rankingChannel
          .invokeMethod<void>(method, arguments)
          .catchError((Object _) {}),
    );
  }

  int? _intArgument(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  void _observeTabs(TabController controller) {
    _tabs = controller;
    if (identical(_observedTabs, controller)) return;
    _observedTabs?.removeListener(_handleTabsChanged);
    _observedTabs = controller;
    _activeIndex = controller.index;
    controller.addListener(_handleTabsChanged);
  }

  void _detachTabs() {
    _observedTabs?.removeListener(_handleTabsChanged);
    _observedTabs = null;
  }

  void _handleTabsChanged() {
    final controller = _observedTabs;
    if (controller == null) return;
    final index = controller.index;
    if (index == _activeIndex) return;
    _activeIndex = index;
    if (!NativeFeedBridge.supported) return;
    _nativeLastSignature = null;
    if (mounted) setState(() {});
  }

  /// Publishes the active ranking to the native feed.
  ///
  /// Only pure data is prepared here; the channel call itself is deferred to a
  /// post-frame callback so `build()` never talks to the platform channel.
  void _syncNativeFeed(
    BuildContext context,
    List<String> modes,
    List<String> titles,
  ) {
    if (modes.isEmpty) return;
    final index = _activeIndex.clamp(0, modes.length - 1);
    _activeIndex = index;
    final mode = modes[index];
    final store = _nativeStore;
    if (store == null || _nativeMode != mode || _nativeDate != dateTime) {
      _scheduleNativeStoreSetup();
      return;
    }
    final strings = I18n.of(context);
    final artworks = <Map<String, Object?>>[
      // Reading the MobX observables here keeps the [Observer] subscribed to
      // both new pages and bookmark state changes.
      for (final item in store.iStores)
        if (item.illusts != null)
          NativeFeedBridge.serializeArtwork(
            item.illusts!,
            isBookmarked: item.state > 0,
          ),
    ];
    final allLabels = [
      for (final (i, mode) in modeList.indexed)
        switch (mode) {
          'day_r18_ai' => '🆁18 AI',
          'day_r18' => '🆁18',
          'week_r18' => '🆁18 ${strings.rank_weekly}',
          'week_r18g' => '🆁18 ${strings.rank_grotesque}',
          _ => strings.mode_list.split(' ')[i],
        },
    ];
    final payload = <String, Object?>{
      'titles': titles,
      'selectedIndex': index,
      'dateMenuTitle': strings.date_duration,
      'editModesMenuTitle': strings.rank_reselect,
      'allModeKeys': modeList,
      'allModeTitles': allLabels,
      'activeModeKeys': modes,
      'artworks': artworks,
      'config': NativeFeedBridge.displayConfig(
        columns: _nativeColumns(context),
      ),
    };
    _scheduleNativeUpdate(jsonEncode(payload), payload);
  }

  int _nativeColumns(BuildContext context) {
    final media = MediaQuery.of(context);
    final portrait = media.orientation == Orientation.portrait;
    if (portrait ? userSetting.crossAdapt : userSetting.hCrossAdapt) {
      final target = math.max(
        (portrait
                ? userSetting.crossAdapterWidth
                : userSetting.hCrossAdapterWidth)
            .toDouble(),
        50.0,
      );
      return math.max((media.size.width / target).toInt(), 1);
    }
    return portrait ? userSetting.crossCount : userSetting.hCrossCount;
  }

  void _scheduleNativeStoreSetup() {
    if (_nativeStoreSetupScheduled) return;
    _nativeStoreSetupScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _nativeStoreSetupScheduled = false;
      if (!mounted || rankStore.inChoice) return;
      final modes = rankStore.modeList;
      if (modes.isEmpty) return;
      final index = _activeIndex.clamp(0, modes.length - 1);
      _activeIndex = index;
      final mode = modes[index];
      if (_nativeStore == null ||
          _nativeMode != mode ||
          _nativeDate != dateTime) {
        _activateNativeStore(mode, dateTime);
        setState(() {});
      }
    });
  }

  void _activateNativeStore(String mode, String? date) {
    final existing = _nativeStore;
    if (existing != null && _nativeMode == mode && _nativeDate == date) {
      unawaited(existing.fetch());
      return;
    }
    existing?.dispose();
    final store = LightingStore(
      ApiForceSource(
        futureGet: (force) =>
            apiClient.getIllustRanking(mode, date, force: force),
        glanceKey: 'rank',
        cacheKey: 'rank.$mode.${date ?? 'latest'}',
      ),
    );
    _nativeStore = store;
    _nativeMode = mode;
    _nativeDate = date;
    unawaited(store.fetch());
  }

  void _scheduleNativeUpdate(String signature, Map<String, Object?> payload) {
    if (signature == _nativeLastSignature) {
      _nativePendingSignature = null;
      _nativePendingPayload = null;
      return;
    }
    _nativePendingSignature = signature;
    _nativePendingPayload = payload;
    if (_nativeUpdateScheduled) return;
    _nativeUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _nativeUpdateScheduled = false;
      if (!mounted) return;
      final signature = _nativePendingSignature;
      final payload = _nativePendingPayload;
      _nativePendingSignature = null;
      _nativePendingPayload = null;
      if (payload == null ||
          signature == null ||
          signature == _nativeLastSignature) {
        return;
      }
      _nativeLastSignature = signature;
      _invokeNative('update', payload);
    });
  }

  IllustStore? _nativeIllustStore(int id) {
    final store = _nativeStore;
    if (store == null) return null;
    for (final item in store.iStores) {
      if (item.id == id || item.illusts?.id == id) return item;
    }
    return null;
  }

  Future<void> _openNativeArtwork(int id) async {
    if (!mounted) return;
    final lightingStore = _nativeStore;
    final store = _nativeIllustStore(id);
    if (lightingStore == null || store == null) {
      await Navigator.of(context, rootNavigator: true).push(
        ArtworkHeroRoute<void>(builder: (_) => IllustLightingPage(id: id)),
      );
      return;
    }
    await Navigator.of(context, rootNavigator: true).push(
      ArtworkHeroRoute<void>(
        builder: (_) => PictureListPage(
          heroString: 'ranking-$id',
          store: store,
          lightingStore: lightingStore,
          iStores: lightingStore.iStores.toList(),
        ),
      ),
    );
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case 'selectMode':
        {
          final index = _intArgument(call.arguments);
          final modes = rankStore.modeList;
          if (index == null || modes.isEmpty) return;
          final target = index.clamp(0, modes.length - 1);
          _activeIndex = target;
          _nativeLastSignature = null;
          _tabs?.animateTo(target);
          _activateNativeStore(modes[target], dateTime);
          if (mounted) setState(() {});
          break;
        }
      case 'pickDate':
        {
          await _showTimePicker(context);
          break;
        }
      case 'editModes':
        {
          rankStore.setInChoice(true);
          break;
        }
      case 'saveModes':
        {
          final raw = call.arguments;
          if (raw is List) {
            final selectedKeys = raw.whereType<String>().toSet();
            if (selectedKeys.isNotEmpty) {
              final map = <int, bool>{
                for (final (i, mode) in modeList.indexed)
                  i: selectedKeys.contains(mode),
              };
              await rankStore.saveChange(map);
              _activeIndex = 0;
              _nativeLastSignature = null;
              final updatedModes = rankStore.modeList;
              if (updatedModes.isNotEmpty) {
                _activateNativeStore(updatedModes.first, dateTime);
              }
              if (mounted) setState(() {});
            }
          }
          break;
        }
      case 'refresh':
        {
          // Re-send the snapshot even when nothing changed so the native
          // refresh control always finishes.
          _nativeLastSignature = null;
          final store = _nativeStore;
          if (store != null) {
            await store.fetch();
            if (!mounted) return;
            setState(() {});
          }
          break;
        }
      case 'loadMore':
        {
          // `loadMore` is disarmed natively until the next `update`, so always
          // publish a snapshot, even when there is no additional page.
          _nativeLastSignature = null;
          final store = _nativeStore;
          if (store != null) {
            await store.fetchNext();
            if (!mounted) return;
            setState(() {});
          }
          break;
        }
      case 'openArtwork':
        {
          final id = _intArgument(call.arguments);
          if (id != null) await _openNativeArtwork(id);
          break;
        }
      case 'toggleBookmark':
        {
          final id = _intArgument(call.arguments);
          final store = id == null ? null : _nativeIllustStore(id);
          if (store != null && store.illusts != null) await store.star();
          break;
        }
      case 'bookmark':
        {
          final arguments = call.arguments;
          if (arguments is! Map) return;
          final id = _intArgument(arguments['id']);
          final store = id == null ? null : _nativeIllustStore(id);
          if (store != null && store.illusts != null) {
            await store.star(
              restrict: arguments['private'] == true ? 'private' : 'public',
              force: true,
            );
          }
          break;
        }
      case 'save':
        {
          final id = _intArgument(call.arguments);
          final store = id == null ? null : _nativeIllustStore(id);
          final illusts = store?.illusts;
          if (illusts != null) await saveStore.saveImage(illusts);
          break;
        }
      case 'muteWork':
        {
          final id = _intArgument(call.arguments);
          if (id == null) return;
          final store = _nativeIllustStore(id);
          await muteStore.insertBanIllusts(
            BanIllustIdPersist(
              illustId: id.toString(),
              name: store?.illusts?.title ?? '',
            ),
          );
          break;
        }
      case 'muteAuthor':
        {
          final id = _intArgument(call.arguments);
          if (id == null) return;
          String name = '';
          for (final store in _nativeStore?.iStores ?? const <IllustStore>[]) {
            if (store.illusts?.user.id == id) {
              name = store.illusts!.user.name;
              break;
            }
          }
          await muteStore.insertBanUserId(id.toString(), name);
          break;
        }
      case 'muteTag':
        {
          final tag = call.arguments;
          if (tag is! String || tag.isEmpty) return;
          String translateName = '';
          final stores = _nativeStore?.iStores;
          if (stores != null) {
            outer:
            for (final store in stores) {
              final tags = store.illusts?.tags;
              if (tags == null) continue;
              for (final item in tags) {
                if (item.name == tag) {
                  translateName = item.translatedName ?? '';
                  break outer;
                }
              }
            }
          }
          await muteStore.insertBanTag(
            BanTagPersist(name: tag, translateName: translateName),
          );
          break;
        }
    }
  }

  @override
  bool get wantKeepAlive => true;
}

class _PhoneRankStrip extends StatefulWidget {
  const _PhoneRankStrip({required this.contentWidth, required this.child});
  final double contentWidth;
  final Widget child;

  @override
  State<_PhoneRankStrip> createState() => _PhoneRankStripState();
}

class _PhoneRankStripState extends State<_PhoneRankStrip> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final overflow = math.max(0.0, widget.contentWidth - box.maxWidth);
    return AnimatedBuilder(
      animation: _scroll,
      child: SingleChildScrollView(controller: _scroll,
        scrollDirection: Axis.horizontal, child: widget.child),
      builder: (context, child) {
        final offset = (_scroll.hasClients ? _scroll.offset : 0.0).clamp(0.0, overflow);
        return Stack(children: [
          child!,
          if (offset > .5) _edge(context, start: true, hidden: offset),
          if (overflow - offset > .5) _edge(context, start: false, hidden: overflow - offset),
        ]);
      },
    );
  });

  Widget _edge(BuildContext context, {required bool start, required double hidden}) {
    final left = start == (Directionality.of(context) == TextDirection.ltr);
    return PositionedDirectional(key: ValueKey(start ? 'rank-blur-start' : 'rank-blur-end'),
      start: start ? 0 : null, end: start ? null : 0,
      width: math.min(9.0, hidden), top: 0, bottom: 0,
      child: ToolbarEdgeShade(direction: left ? AxisDirection.right : AxisDirection.left));
  }
}
