import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:pixez/bridge/native_artwork_detail_bridge.dart';
import 'package:pixez/bridge/native_shell.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/hoster.dart';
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

import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart' show Drag;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/deep_link_plugin.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/Init/guide_page.dart';
import 'package:pixez/page/hello/new/new_page.dart';
import 'package:pixez/page/hello/ranking/rank_page.dart';
import 'package:pixez/page/hello/recom/recom_spotlight_page.dart';
import 'package:pixez/page/hello/setting/setting_page.dart';
import 'package:pixez/page/preview/preview_page.dart';
import 'package:pixez/page/search/search_page.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class HelloPage extends StatefulWidget {
  @override
  _HelloPageState createState() => _HelloPageState();
}

class _HelloPageState extends State<HelloPage> {
  Route<dynamic>? _homeRoute;
  StreamSubscription? _sub, _saves;
  String? _avatarUrl, _avatarPath;
  Object? _sent;
  double? _scrollRange;
  late int index;
  late PageController _pageController;
  double? bottomNavigatorHeight = null;
  late List<Widget> _lists;
  final _searchKey = GlobalKey<SearchPageState>();
  final _settingsKey = GlobalKey<SettingPageState>();

  @override
  void dispose() {
    if (Platform.isIOS) nativeShell.detach(_homeRoute);
    _saves?.cancel();
    _sub?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    _lists = <Widget>[
      Observer(
        builder: (context) {
          final account = accountStore.now;
          if (account != null) {
            return RecomSpolightPage(key: ValueKey(account.userId));
          }
          return _guestPreview(context, cacheHome: true);
        },
      ),
      Observer(
        builder: (context) {
          if (accountStore.now != null)
            return RankPage();
          else
            return _guestPreview(context);
        },
      ),
      Builder(
        builder: (context) => Padding(
          padding: EdgeInsets.only(
            left: usesIPadLayout(context) ? 80.0 : 0.0,
          ),
          child: NewPage(),
        ),
      ),
      SearchPage(key: _searchKey),
      SettingPage(key: _settingsKey, nativeHome: true, transparentMenu: Platform.isIOS),
    ];
    Constants.type = 0;
    fetcher.context = context;
    index = userSetting.materialWelcomePageIndex;
    _pageController = PageController(
      initialPage: userSetting.materialWelcomePageIndex,
    );
    super.initState();
    NativeArtworkDetailBridge.attach(context);
    saveStore.ctx = this.context;
    _saves = saveStore.saveStream.listen((stream) {
      saveStore.listenBehavior(stream);
    });
    initLinksStream();
    initPlatformState();
  }

  Widget _guestPreview(BuildContext context, {bool cacheHome = false}) => PreviewPage(
    cacheHome: cacheHome,
    showLoginPrompt: usesIPadLayout(context) &&
        Prefer.getInt('language_num') != null,
  );

  Future<void> initPlatformState() async {
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      if (mounted && !DemoMode.active && Prefer.getInt('language_num') == null) {
        if (Platform.isIOS) {
          NativeArtworkDetailBridge.openOOBE();
          return;
        }
        Navigator.of(
          context,
        ).pushReplacement(MaterialPageRoute(builder: (context) => GuidePage()));
      }
    });
  }

  Future<void> initLinksStream() async {
    try {
      Uri? initialLink = await DeepLinkPlugin.getInitialUri();
      if (!mounted) return;
      if (initialLink != null) Leader.pushWithUri(context, initialLink);
      _sub = DeepLinkPlugin.uriLinkStream.listen(
        (Uri? link) => Leader.pushWithUri(context, link!),
      );
    } catch (e) {
      print(e);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Platform.isIOS) {
      _homeRoute = ModalRoute.of(context);
      nativeShell.attach(_homeRoute, _handleShell);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (Platform.isIOS) {
      return Observer(builder: (context) {
        final strings = I18n.of(context);
        final theme = Theme.of(context);
        final account = accountStore.now;
        final visible = ModalRoute.isCurrentOf(context) == true && !fullScreenStore.fullscreen;
        final avatarUrl = account?.userImage;
        if (avatarUrl != _avatarUrl) {
          _avatarUrl = avatarUrl;
          _avatarPath = null;
          if (avatarUrl != null && avatarUrl.isNotEmpty) _loadAvatar(avatarUrl);
        }
        final labels = [strings.home, strings.rank, strings.quick_view, strings.search, strings.more];
        final tint = theme.colorScheme.primary.toARGB32();
        final appearance = userSetting.themeMode.name;
        final state = (index, strings, tint, appearance, visible, account?.name, _avatarPath);
        if (_sent != state) {
          _sent = state;
          final payload = {
            'index': index, 'labels': labels, 'tint': tint, 'appearance': appearance,
            'visible': visible, 'account': account?.name, 'avatar': _avatarPath,
          };
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _sent == state) {
              NativeShellNavigation.channel.invokeMethod<void>('configure', payload);
            }
          });
        }
        final nativeTabBacked = index == 4 || (index != 2 && account != null);
        return Scaffold(
          backgroundColor: nativeTabBacked ? Colors.transparent : null,
          extendBody: true,
          body: Opacity(
            opacity: nativeTabBacked ? 0.0 : 1.0,
            child: IgnorePointer(
              ignoring: nativeTabBacked,
              child: _buildPageView(context),
            ),
          ),
        );
      });
    }
    if (bottomNavigatorHeight == null) {
      bottomNavigatorHeight = MediaQuery.of(context).padding.bottom + 80;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth > constraints.maxHeight;
        final pages = _buildPageView(context);
        return Scaffold(
          body: wide ? Row(children: [..._buildRail(context), Expanded(child: pages)]) : pages,
          extendBody: true,
          bottomNavigationBar: wide
              ? null
              : Observer(
                  builder: (context) {
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 400),
                      transform: Matrix4.translationValues(
                        0,
                        fullScreenStore.fullscreen ? bottomNavigatorHeight! : 0,
                        0,
                      ),
                      child: _desktopNavigation(context),
                    );
                  },
                ),
        );
      },
    );
  }

  List<Widget> _buildRail(BuildContext context) {
    return [
      Stack(
        children: [
          NavigationRail(
            selectedIndex: index,
            labelType: NavigationRailLabelType.all,
            onDestinationSelected: (int index) {
              HapticUtil.selectionClick();
              if (this.index == index) {
                topStore.setTop("${index + 1}00");
              }
              _pageController.jumpToPage(index);
              setState(() {
                this.index = index;
              });
            },
            destinations: <NavigationRailDestination>[
              NavigationRailDestination(
                icon: Icon(Apple.CupertinoIcons.house),
                label: Text(I18n.of(context).home),
              ),
              NavigationRailDestination(
                icon: Icon(Apple.CupertinoIcons.chart_bar),
                label: Text(I18n.of(context).rank),
              ),
              NavigationRailDestination(
                icon: Icon(Apple.CupertinoIcons.heart_fill),
                label: Text(I18n.of(context).quick_view),
              ),
              NavigationRailDestination(
                icon: Icon(Apple.CupertinoIcons.search),
                label: Text(I18n.of(context).search),
              ),
              NavigationRailDestination(
                icon: Icon(Apple.CupertinoIcons.ellipsis),
                label: Text(I18n.of(context).more),
              ),
            ],
          ),
          Positioned(
            left: 0.0,
            right: 0.0,
            bottom: 0.0,
            child: Padding(
              padding: EdgeInsets.only(
                left: MediaQuery.of(context).padding.left,
                bottom: MediaQuery.of(context).padding.bottom + 4.0,
              ),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary,
                    width: 2,
                  ),
                ),
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: accountStore.now != null
                      ? PainterAvatar(
                          url: accountStore.now!.userImage,
                          id: int.tryParse(accountStore.now!.userId) ?? 0,
                        )
                      : Container(),
                ),
              ),
            ),
          ),
        ],
      ),
      const VerticalDivider(thickness: 1, width: 1),
    ];
  }

  Future<void> _loadAvatar(String url) async {
    try {
      final file = await pixivCacheManager?.getSingleFile(url, headers: Hoster.header(url: url));
      if (mounted && file != null && _avatarUrl == url) setState(() => _avatarPath = file.path);
    } on Exception {
      // UIKit displays the system account symbol when the avatar is unavailable.
    }
  }

  Future<void> _handleShell(MethodCall call) async {
    if (!mounted) return;
    if (call.method == 'select') {
      _selectDestination(call.arguments as int);
    } else if (call.method == 'profile' && accountStore.now != null) {
      final id = int.tryParse(accountStore.now!.userId);
      if (id != null) {
        if (Platform.isIOS) {
          NativeShellNavigation.channel.invokeMethod<void>('openUserProfile', id);
        } else {
          Leader.push(context, UsersPage(id: id));
        }
      }
    }
  }

  int? _destination;

  void _selectDestination(int destination) {
    final home = ModalRoute.of(context);
    if (home == null || !home.isActive) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (!home.isCurrent) {
      home.navigator?.popUntil((route) => identical(route, home) || route.isFirst);
    }
    if (index == destination) {
      if (destination == 4 && Platform.isIOS) {
        const MethodChannel('pixez/settings').invokeMethod<void>('popToRoot');
      }
      topStore.setTop("${destination + 1}00");
    } else {
      if (Platform.isIOS) {
        // Requirement #10: Instant tab switch on iOS via IndexedStack so entering
        // Quick View / 动态 / 排行 / 搜索 NEVER plays a horizontal slide animation
        // and all tabs stay warm with cached snapshots!
        _destination = null;
        if (destination == 3) _searchKey.currentState?.refreshGrid();
        setState(() => index = destination);
        _scrollRange = null;
        return;
      }
      if (!_pageController.hasClients) return;
      _destination = destination;
      _pageController.animateToPage(destination, duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic).whenComplete(() {
          if (mounted && _destination == destination) {
            _destination = null;
            setState(() => index = _pageController.page?.round() ?? destination);
          }
        });
      setState(() => index = destination);
      _scrollRange = null;
    }
  }

  Widget _desktopNavigation(BuildContext context) {
    return ClipRRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: NavigationBar(
          height: 68,
          backgroundColor: Theme.of(
            context,
          ).colorScheme.surface.withValues(alpha: 0.9),
          destinations: [
            NavigationDestination(
              icon: Icon(Apple.CupertinoIcons.house),
              label: I18n.of(context).home,
            ),
            NavigationDestination(
              icon: Icon(Apple.CupertinoIcons.chart_bar),
              label: I18n.of(context).rank,
            ),
            NavigationDestination(
              icon: Icon(Apple.CupertinoIcons.heart_fill),
              label: I18n.of(context).quick_view,
            ),
            NavigationDestination(
              icon: Icon(Apple.CupertinoIcons.search),
              label: I18n.of(context).search,
            ),
            NavigationDestination(
              icon: Icon(Apple.CupertinoIcons.ellipsis),
              label: I18n.of(context).more,
            ),
          ],
          selectedIndex: index,
          onDestinationSelected: (value) {
            HapticUtil.selectionClick();
            if (this.index == value) {
              topStore.setTop("${value + 1}00");
            }
            setState(() {
              this.index = value;
            });
            if (_pageController.hasClients) _pageController.jumpToPage(value);
          },
        ),
      ),
    );
  }

  Widget _buildPageView(BuildContext context) {
    if (Platform.isIOS) {
      return IndexedStack(
        index: index,
        children: [
          for (var page = 0; page < _lists.length; page++)
            NotificationListener<Notification>(
              onNotification: (event) {
                if (page != index || !nativeShell.atHome) return false;
                final metrics = switch (event) {
                  ScrollMetricsNotification n => n.metrics,
                  ScrollStartNotification n => n.metrics,
                  _ => null,
                };
                if (metrics == null ||
                    metrics.axis != Axis.vertical ||
                    !metrics.maxScrollExtent.isFinite) {
                  return false;
                }
                final range = metrics.maxScrollExtent - metrics.minScrollExtent;
                if (range != _scrollRange) {
                  _scrollRange = range;
                  NativeShellNavigation.channel.invokeMethod<void>('scroll', range);
                }
                return false;
              },
              child: _lists[page],
            ),
        ],
      );
    }
    return PageView.builder(
      itemCount: 5,
      controller: _pageController,
      onPageChanged: (index) {
        if (_destination != null && _destination != index) return;
        if (index == 3) _searchKey.currentState?.refreshGrid();
        setState(() {
          this.index = index;
        });
        _scrollRange = null;
      },
      itemBuilder: (_, page) => _lists[page],
    );
  }
}

class IPadReadingPage extends StatefulWidget {
  const IPadReadingPage({
    super.key,
    required this.child,
    this.landscapeWidth = 940,
    this.portraitWidth = 940,
    this.landscapeSideInset,
  });
  final double landscapeWidth, portraitWidth;
  final double? landscapeSideInset;
  final Widget child;

  @override
  State<IPadReadingPage> createState() => _IPadReadingPageState();
}

class _IPadReadingPageState extends State<IPadReadingPage> {
  final _scrollables = <ScrollableState, int>{};
  Drag? _marginDrag;

  bool _trackScrollables(Notification notification) {
    final (source, depth) = switch (notification) {
      ScrollMetricsNotification n => (n.context, n.depth),
      ScrollNotification n => (n.context, n.depth),
      _ => (null, 0),
    };
    if (source != null) {
      final scrollable = Scrollable.maybeOf(source, axis: Axis.vertical);
      if (scrollable != null) _scrollables[scrollable] = depth;
    }
    return false;
  }

  void _startDrag(DragStartDetails details) {
    _scrollables.removeWhere((scrollable, _) => !scrollable.mounted);
    final centerX = (context.findRenderObject()! as RenderBox)
        .localToGlobal(Offset(MediaQuery.sizeOf(context).width / 2, 0)).dx;
    final inside = Offset(centerX, details.globalPosition.dy);
    ScrollableState? selected;
    int bestDepth = -1;
    for (final entry in _scrollables.entries) {
      final scrollable = entry.key;
      final box = scrollable.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if (!scrollable.position.hasContentDimensions ||
          !scrollable.position.physics.shouldAcceptUserOffset(scrollable.position)) continue;
      if (entry.value < bestDepth || !(Offset.zero & box.size).contains(box.globalToLocal(inside))) continue;
      selected = scrollable;
      bestDepth = entry.value;
    }
    if (selected != null) {
      _marginDrag = selected.position.drag(details, () => _marginDrag = null);
    }
  }

  Widget _margin() => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onVerticalDragStart: _startDrag,
    onVerticalDragUpdate: (details) => _marginDrag?.update(details),
    onVerticalDragEnd: (details) => _marginDrag?.end(details),
    onVerticalDragCancel: () => _marginDrag?.cancel(),
  );

  @override
  void dispose() {
    _marginDrag?.cancel();
    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    if (!usesIPadLayout(context)) return widget.child;
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final sideInset = landscape ? widget.landscapeSideInset : null;
    final maxWidth = landscape ? widget.landscapeWidth : widget.portraitWidth;
    return Scaffold(body: LayoutBuilder(builder: (context, box) {
      const minMargin = 20.0;
      final margin = ((box.maxWidth - maxWidth) / 2).clamp(minMargin, box.maxWidth / 2).toDouble();
      final leftMargin = sideInset == null ? margin : sideInset;
      final rightMargin = sideInset ?? margin;
      return Stack(children: [
        Positioned.fill(left: leftMargin, right: rightMargin, child: NotificationListener<Notification>(
          onNotification: _trackScrollables,
          child: widget.child,
        )),
        if (leftMargin > 0)
          Positioned(left: 0, top: 0, bottom: 0, width: leftMargin, child: _margin()),
        if (rightMargin > 0)
          Positioned(right: 0, top: 0, bottom: 0, width: rightMargin, child: _margin()),
      ]);
    }));
  }
}
