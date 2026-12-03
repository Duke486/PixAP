import 'package:flutter/cupertino.dart' as Apple;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful, but WITHOUT ANY
 *  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 *  FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with
 *  this program. If not, see <http://www.gnu.org/licenses/>.
 */

import 'package:pixez/component/ipad_surface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/novel/history/novel_history_page.dart';
import 'package:pixez/page/novel/new/novel_new_page.dart';
import 'package:pixez/page/novel/rank/novel_rank_page.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:pixez/page/novel/recom/novel_recom_page.dart';
import 'package:pixez/page/novel/search/novel_search_page.dart';

class NovelRail extends StatefulWidget {
  @override
  _NovelRailState createState() => _NovelRailState();
}

class _NovelRailState extends State<NovelRail> {
  int selectedIndex = 0;
  DateTime? _preTime;
  late final _pageList = [
    NovelRecomPage(),
    NovelRankPage(),
    NovelNewPage(),
    NovelSearchPage(),
    _NovelMorePage(onReturnToArtworks: _openArtworks),
  ];
  late PageController _pageController;

  @override
  void initState() {
    _pageController = PageController();
    Constants.type = 1;
    super.initState();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, result) async {
        userSetting.setAnimContainer(!userSetting.animContainer);
        if (didPop) return;
        if (!userSetting.isReturnAgainToExit) {
          return;
        }
        if (_preTime == null ||
            DateTime.now().difference(_preTime!) > Duration(seconds: 2)) {
          setState(() {
            _preTime = DateTime.now();
          });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            duration: Duration(seconds: 1),
            content: Text(I18n.of(context).return_again_to_exit),
          ));
        }
      },
      canPop: !userSetting.isReturnAgainToExit ||
          _preTime != null &&
              DateTime.now().difference(_preTime!) <= Duration(seconds: 2),
      child: Scaffold(
        floatingActionButton: SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: I18n.of(context).illust_page,
            icon: const Icon(CupertinoIcons.photo),
            onPressed: _openArtworks,
          ),
        ),
        extendBody: usesCompactAppleLayout(context),
        bottomNavigationBar: usesAppleControls(context) && !usesIPadLayout(context)
            ? SizedBox(height: 62 + MediaQuery.viewPaddingOf(context).bottom, child: _appleNavigation(context, compact: true))
            : usesIPadLayout(context) ? null : _buildNavigationBar(context),
        body: Row(children: [
          if (usesIPadLayout(context)) SafeArea(right: false, child: Padding(padding: const EdgeInsets.all(8),
            child: SizedBox(width: 64, height: 294, child: _appleNavigation(context, compact: false)))),
          Expanded(child: PageView.builder(
            itemCount: _pageList.length,
            controller: _pageController,
            onPageChanged: (index) {
              setState(() {
                this.selectedIndex = index;
              });
            },
            itemBuilder: (context, index) {
              return usesCompactAppleLayout(context) ? SafeArea(top: false, child: _pageList[index]) : _pageList[index];
            })),
        ]),
      ),
    );
  }

  void _openArtworks() {
    const MethodChannel('pixez/novelHost').invokeMethod('dismiss');
  }

  Widget _appleNavigation(BuildContext context, {required bool compact}) {
    final strings = I18n.of(context);
    return NativeGlassControl(phoneTabs: compact, pages: _pageController, index: selectedIndex,
      tint: Theme.of(context).colorScheme.primary,
      labels: [strings.home, strings.rank, strings.news, strings.search, strings.more], onSelect: _select);
  }

  void _select(int index) {
        HapticUtil.selectionClick();
        if (this.selectedIndex == index) {
          topStore.setTop("${index + 1}00");
        }
        setState(() {
          this.selectedIndex = index;
        });
        if (_pageController.hasClients) _pageController.animateToPage(index, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);

  }

  NavigationBar _buildNavigationBar(BuildContext context) {
    return NavigationBar(
      destinations: [
        NavigationDestination(
            icon: Icon(Apple.CupertinoIcons.house), label: I18n.of(context).home),
        NavigationDestination(
            icon: Icon(
              Apple.CupertinoIcons.chart_bar,
            ),
            label: I18n.of(context).rank),
        NavigationDestination(
            icon: Icon(Apple.CupertinoIcons.heart_fill), label: I18n.of(context).news),
        NavigationDestination(
            icon: Icon(Apple.CupertinoIcons.search), label: I18n.of(context).search),
        NavigationDestination(
            icon: Icon(Apple.CupertinoIcons.gear), label: I18n.of(context).setting)
      ],
      selectedIndex: selectedIndex,
      onDestinationSelected: _select,
    );
  }
}

class _NovelMorePage extends StatelessWidget {
  final VoidCallback onReturnToArtworks;
  const _NovelMorePage({required this.onReturnToArtworks});

  @override
  Widget build(BuildContext context) {
    final l10n = I18n.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.more)),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(CupertinoIcons.clock),
            title: Text(l10n.novel_history),
            trailing: const Icon(CupertinoIcons.chevron_forward, size: 16),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => NovelHistory()),
            ),
          ),
          ListTile(
            leading: const Icon(CupertinoIcons.photo),
            title: Text(l10n.illust_page),
            trailing: const Icon(CupertinoIcons.chevron_forward, size: 16),
            onTap: onReturnToArtworks,
          ),
        ],
      ),
    );
  }
}
