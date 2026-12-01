import 'package:flutter/cupertino.dart' as Apple;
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
import 'package:pixez/component/confirm_action.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/utils/haptic_util.dart';

class NovelHistory extends StatefulWidget {
  @override
  _NovelHistoryState createState() => _NovelHistoryState();
}

class _NovelHistoryState extends State<NovelHistory> {
  @override
  void initState() {
    novelHistoryStore.fetch();
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) {
        return Scaffold(
          appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context), title: Text(I18n.of(context).history)),
          floatingActionButton: GalleryFavoriteButton(heroTag: 'novel-history-clear',
            child: Icon(Apple.CupertinoIcons.trash),
            onPressed: () async {
              HapticUtil.selectionClick();
              final accepted = await confirmAction(context, title: I18n.of(context).clean_history, action: I18n.of(context).delete, destructive: true, message: I18n.of(context).novel_history);
if (accepted) {
                novelHistoryStore.deleteAll();
              }
            },
          ),
          body: novelHistoryStore.data.isNotEmpty
              ? isIPhone
                    ? GridView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 6,
                          mainAxisSpacing: 6,
                          mainAxisExtent:
                              64 +
                              MediaQuery.textScalerOf(context).scale(16) * 5,
                        ),
                        itemCount: novelHistoryStore.data.length,
                        itemBuilder: (context, index) {
                          final novel = novelHistoryStore.data[index];
                          return Card(
                            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {
                                HapticUtil.selectionClick();
                                Leader.push(
                                  context,
                                  NovelViewerPage(id: novel.novelId),
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      novel.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      novel.userName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                    const Spacer(),
                                    Align(
                                      alignment: AlignmentDirectional.bottomEnd,
                                      child: IconButton(
                                        tooltip: I18n.of(context).delete,
                                        icon: const Icon(Apple.CupertinoIcons.trash),
                                        onPressed: () {
                                          HapticUtil.selectionClick();
                                          novelHistoryStore.delete(
                                            novel.novelId,
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      )
                    : ListView.builder(
                        itemBuilder: (context, index) {
                          final novel = novelHistoryStore.data[index];
                          return ListTile(
                            title: Text(novel.title),
                            subtitle: Text(novel.userName),
                            onTap: () {
                              HapticUtil.selectionClick();
                              Leader.push(
                                context,
                                NovelViewerPage(id: novel.novelId),
                              );
                            },
                            trailing: IconButton(
                              icon: Icon(Apple.CupertinoIcons.trash_fill),
                              onPressed: () {
                                HapticUtil.selectionClick();
                                novelHistoryStore.delete(novel.novelId);
                              },
                            ),
                          );
                        },
                        itemCount: novelHistoryStore.data.length,
                      )
              : Container(),
        );
      },
    );
  }
}
