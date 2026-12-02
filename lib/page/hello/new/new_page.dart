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

import 'package:pixez/component/ipad_surface.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/sort_group.dart';
import 'package:pixez/component/progressive_toolbar_blur.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/follow/follow_list.dart';
import 'package:pixez/page/hello/new/illust/new_illust_page.dart';
import 'package:pixez/page/preview/preview_page.dart';
import 'package:pixez/page/user/bookmark/bookmark_page.dart';
import 'package:pixez/page/watchlist/watchlist.dart';
import 'package:pixez/utils/haptic_util.dart';

class NewPage extends StatefulWidget {
  final String newRestrict, bookRestrict, painterRestrict;

  const NewPage({
    Key? key,
    this.newRestrict = "public",
    this.bookRestrict = "public",
    this.painterRestrict = "public",
  }) : super(key: key);

  @override
  _NewPageState createState() => _NewPageState();
}

class _NewPageState extends State<NewPage>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin {
  late TabController _tabController;
  static const _bookmarkTab = 0;
  static const _activityTab = 1;
  static const _watchlistTab = 2;
  static const _followingTab = 3;
  static const _scrollTargets = ['302', '301', '303', '304'];
  final _filterIndices = [0, 0, 0, 0];
  final Set<int> _mountedTabs = {0, 1};
  static const _activityRestrictions = ['all', 'public', 'private'];
  static const _visibilityRestrictions = ['public', 'private'];
  static const _quickBarChannel = MethodChannel('pixez/quickViewBar');
  bool _nativeBarActive = false;
  String? _lastBarSignature;
  late StreamSubscription<String> subscription;

  @override
  void initState() {
    _tabController = TabController(length: 4, vsync: this);
    super.initState();
    if (Platform.isIOS) {
      _quickBarChannel.setMethodCallHandler((call) async {
        if (!mounted) return null;
        if (call.method == 'selectTab' && call.arguments is int) {
          final i = (call.arguments as int).clamp(0, 3);
          if (_tabController.index == i) topStore.setTop(_scrollTargets[i]);
          _mountedTabs.add(i);
          _tabController.index = i;
          setState(() {});
        } else if (call.method == 'selectFilter' && call.arguments is int) {
          final idx = call.arguments as int;
          setState(() => _filterIndices[_tabController.index] = idx);
        }
        return null;
      });
    }
    subscription = topStore.topStream.listen((event) {
      if (event == '300') topStore.setTop(_scrollTargets[_tabController.index]);
    });
  }

  void _syncNativeQuickBar(List<String> tabs, List<String> filters) {
    if (!Platform.isIOS) return;
    final tab = _tabController.index;
    final filterIdx = _filterIndices[tab];
    final sig = '${tabs.join("|")}#$tab#${filters.join("|")}#$filterIdx';
    if (_lastBarSignature == sig) return;
    _lastBarSignature = sig;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        final ok = await _quickBarChannel.invokeMethod<bool>('update', {
          'tabs': tabs,
          'tabIndex': _tabController.index,
          'filters': filters,
          'filterIndex': _filterIndices[_tabController.index],
        });
        if (ok == true && !_nativeBarActive && mounted) {
          setState(() => _nativeBarActive = true);
        }
      } on MissingPluginException {
        // Widget tests run without the native iOS shell.
      }
    });
  }

  @override
  void dispose() {
    subscription.cancel();
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (Platform.isIOS) {
      return const SizedBox.shrink();
    }
    return Observer(
      builder: (context) {
        if (accountStore.now != null) {
          final glassToolbar = usesAppleControls(context);
          final id = int.parse(accountStore.now!.userId);
          final compactLayout = usesCompactAppleLayout(context);
          final double top = compactLayout
              ? MediaQuery.paddingOf(context).top + 96
              : kToolbarHeight + MediaQuery.paddingOf(context).top;
          final labels = [
            I18n.of(context).bookmark,
            I18n.of(context).news,
            I18n.of(context).watchlist,
            I18n.of(context).news_follow_title,
          ];
          void select(int i) {
            HapticUtil.selectionClick();
            final target = i.clamp(0, 3);
            if (_tabController.index == target) topStore.setTop(_scrollTargets[target]);
            setState(() {
              _mountedTabs.add(target);
              _tabController.index = target;
            });
          }

          final topInset = glassToolbar ? top : 0.0;
          final bookRestriction =
              _visibilityRestrictions[_filterIndices[_bookmarkTab]];
          final activityRestriction =
              _activityRestrictions[_filterIndices[_activityTab]];
          final followRestriction =
              _visibilityRestrictions[_filterIndices[_followingTab]];
          Widget buildSubTab(int idx) => switch (idx) {
                0 => BookmarkPage(
                    key: ValueKey((id, bookRestriction)),
                    id: id,
                    restrict: bookRestriction,
                    topInset: topInset,
                    showFilter: !glassToolbar,
                  ),
                1 => NewIllustPage(
                    key: ValueKey((id, activityRestriction)),
                    restrict: activityRestriction,
                    topInset: topInset,
                    showFilter: !glassToolbar,
                  ),
                2 => WatchlistPage(topInset: topInset),
                _ => FollowList(
                    key: ValueKey((id, followRestriction)),
                    id: id,
                    restrict: followRestriction,
                    topInset: topInset,
                    showFilter: !glassToolbar,
                  ),
              };
          final pages = AnimatedBuilder(
            animation: _tabController,
            builder: (context, _) {
              final currentTab = _tabController.index;
              _mountedTabs.add(currentTab);
              return IndexedStack(
                index: currentTab,
                children: [
                  for (var idx = 0; idx < 4; idx++)
                    _mountedTabs.contains(idx)
                        ? buildSubTab(idx)
                        : const SizedBox.shrink(),
                ],
              );
            },
          );
          if (glassToolbar) {
            final visibilityLabels = [
              I18n.of(context).public,
              I18n.of(context).private,
            ];
            return Stack(
              fit: StackFit.expand,
              children: [
                pages,
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: top,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const ProgressiveToolbarBlur(),
                      SafeArea(
                        minimum: EdgeInsets.symmetric(
                          horizontal: usesCompactAppleLayout(context) ? 8 : 0,
                        ),
                        bottom: false,
                        child: LayoutBuilder(
                          builder: (context, bounds) => AnimatedBuilder(
                            animation: _tabController,
                            builder: (context, _) {
                              final tab = _tabController.index;
                              final compact = usesCompactAppleLayout(context);
                              final filterLabels = tab == _activityTab
                                  ? [I18n.of(context).all, ...visibilityLabels]
                                  : visibilityLabels;
                              _syncNativeQuickBar(
                                labels,
                                tab == _watchlistTab ? const <String>[] : filterLabels,
                              );
                              if (_nativeBarActive) {
                                return const SizedBox.shrink();
                              }
                              final filterWidth = tab == _activityTab && compact
                                  ? (bounds.maxWidth * .47)
                                      .clamp(156.0, 184.0)
                                      .toDouble()
                                  : (bounds.maxWidth * .41)
                                      .clamp(0.0, 146.0)
                                      .toDouble();
                              final pickerMaxWidth = compact
                                  ? bounds.maxWidth - filterWidth - 8
                                  : bounds.maxWidth * .54;
                              final filter = SortGroup(
                                key: ValueKey(tab),
                                compact: true,
                                initIndex: _filterIndices[tab],
                                children: filterLabels,
                                onChange: (int index) => setState(
                                  () => _filterIndices[tab] = index,
                                ),
                              );
                              if (compact) {
                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(height: 2),
                                    Center(
                                      child: GlassSegmentPicker(
                                        compact: true,
                                        maxWidth: bounds.maxWidth - 16,
                                        labels: labels,
                                        index: tab,
                                        onSelect: select,
                                      ),
                                    ),
                                    if (tab != _watchlistTab) ...[
                                      const SizedBox(height: 6),
                                      Center(
                                        child: SizedBox(
                                          height: 40,
                                          child: filter,
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                              }
                              return Row(
                                textDirection: TextDirection.ltr,
                                children: [
                                  const Spacer(),
                                  GlassSegmentPicker(
                                    compact: true,
                                    maxWidth: pickerMaxWidth,
                                    labels: labels,
                                    index: tab,
                                    onSelect: select,
                                  ),
                                  Expanded(
                                    child: tab == _watchlistTab
                                        ? const SizedBox.shrink()
                                        : Align(
                                            alignment: Alignment.centerLeft,
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 4,
                                                  ),
                                              child: filter,
                                            ),
                                          ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }

          return Column(
            children: [
              AppBar(
                automaticallyImplyLeading: false,
                title: IPadPageTabs(
                  tabs: TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    indicatorSize: TabBarIndicatorSize.label,
                    onTap: select,
                    tabs: [for (final label in labels) Tab(text: label)],
                  ),
                ),
              ),
              Expanded(child: pages),
            ],
          );
        }
        return const LoginInFirst();
      },
    );
  }

  @override
  bool get wantKeepAlive => true;
}
