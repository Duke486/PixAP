import 'package:flutter/cupertino.dart' as Apple;
import 'package:flutter/cupertino.dart' show showCupertinoModalPopup, CupertinoActionSheet, CupertinoActionSheetAction;
import 'dart:io';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/component/confirm_action.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/component/ipad_surface.dart';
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

import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/search/result_illust_list.dart';
import 'package:pixez/utils/haptic_util.dart';

class BookTagPage extends StatefulWidget {
  @override
  _BookTagPageState createState() => _BookTagPageState();
}

class _BookTagPageState extends State<BookTagPage>
    with TickerProviderStateMixin {
  bool edit = false;

  late TabController _tabController;

  @override
  void initState() {
    _tabController =
        TabController(length: bookTagStore.bookTagList.length, vsync: this);
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (edit)
      return Observer(builder: (context) {
        return Container(
          child: Column(
            children: [
              AppBar(
                elevation: 0.0,
                backgroundColor: Colors.transparent,
                actions: [
                  IconButton(
                      icon: Icon(Apple.CupertinoIcons.arrow_down_to_line),
                      onPressed: () {
                        setState(() {
                          edit = false;
                        });
                      })
                ],
              ),
              Expanded(child: _buildTagChip())
            ],
          ),
        );
      });
    return Observer(builder: (_) {
      if (_tabController.length != bookTagStore.bookTagList.length) {
        var index = (_tabController.index >= bookTagStore.bookTagList.length)
            ? bookTagStore.bookTagList.length - 1
            : _tabController.index;
        index = (index < 0) ? 0 : index;
        _tabController = TabController(
            initialIndex: index,
            length: bookTagStore.bookTagList.length,
            vsync: this);
      }
      if (bookTagStore.bookTagList.isEmpty) {
        // Tags are added from the tag long-press menu on the detail page;
        // without a hint the empty page looks broken.
        return Scaffold(
          appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context), elevation: 0.0),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Text(
                I18n.of(context).favorited_tag_empty_hint,
                textAlign: TextAlign.center,
              ),
            ),
          ),
          floatingActionButton: GalleryFavoriteButton(heroTag: 'bookmark-tags-close',
            onPressed: () {
              Navigator.of(context).pop();
            },
            child: Icon(Apple.CupertinoIcons.xmark),
          ),
        );
      }
      return Scaffold(
        appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context),
          elevation: 0.0,
          title: IPadPageTabs(tabs: TabBar(
            onTap: (i) {
              HapticUtil.selectionClick();
            },
            isScrollable: true,
            controller: _tabController,
            indicatorSize: TabBarIndicatorSize.label,
            tabs: [
              for (var i in bookTagStore.bookTagList)
                Tab(
                  text: i,
                )
            ],
          )),
          actions: [
              IconButton(icon: const Icon(CupertinoIcons.list_bullet),
                tooltip: I18n.of(context).bookmark_tag,
                onPressed: () async {
                  final tags = List<String>.of(bookTagStore.bookTagList);
                  final choice = Platform.isIOS
                      ? await NativeFeedback.choose(I18n.of(context).bookmark_tag, tags)
                      : await showCupertinoModalPopup<int>(context: context, builder: (sheet) =>
                          CupertinoActionSheet(title: Text(I18n.of(context).bookmark_tag), actions: [
                            for (final (i, tag) in tags.indexed) CupertinoActionSheetAction(
                              onPressed: () => Navigator.pop(sheet, i), child: Text(tag)),
                          ]));
                  if (choice == null || !mounted) return;
                  final current = bookTagStore.bookTagList.indexOf(tags[choice]);
                  if (current >= 0) _tabController.animateTo(current);
                }),
            IconButton(
                icon: Icon(
                  Apple.CupertinoIcons.arrow_uturn_left,
                ),
                onPressed: () {
                  setState(() {
                    edit = true;
                  });
                }),
          ],
        ),
        body: TabBarView(controller: _tabController, children: [
          for (var j in bookTagStore.bookTagList)
            ResultIllustList(
              word: j,
            )
        ]),
        floatingActionButton: GalleryFavoriteButton(heroTag: 'bookmark-tags-close',
          onPressed: () {
            Navigator.of(context).pop();
          },
          child: Icon(Apple.CupertinoIcons.xmark),
        ),

      );
    });
  }

  Widget _buildTagChip() {
    final _items = bookTagStore.bookTagList;
    return ReorderableListView(
      children: <Widget>[
        for (int index = 0; index < _items.length; index += 1)
          Dismissible(
            key: Key(_items[index]),
            onDismissed: (direction) {
              setState(() {
                _items.removeAt(index);
              });
            },
            confirmDismiss: (direction) async {
              await _deleteConfirm(_items[index]);
              return null;
            },
            background: Container(
              color: Colors.red,
              child: Icon(Apple.CupertinoIcons.trash_fill),
            ),
            child: ListTile(
              key: Key('$index'),
              title: Text('${_items[index]}'),
            ),
          ),
      ],
      onReorderItem: (int oldIndex, int newIndex) {
        setState(() {
          final item = _items.removeAt(oldIndex);
          _items.insert(newIndex, item);
          bookTagStore.adjustBookTag(_items);
        });
      },
    );
  }

  Future _deleteConfirm(String i) async {
    final strings = I18n.of(context);
    if (await confirmAction(context, title: strings.delete, message: i, action: strings.delete, destructive: true)) {
      bookTagStore.unBookTag(i);
    }
  }
}
