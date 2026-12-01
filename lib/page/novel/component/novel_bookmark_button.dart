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

import 'package:pixez/i18n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/utils/haptic_util.dart';

class NovelBookmarkButton extends StatefulWidget {
  final Novel novel;

  const NovelBookmarkButton({Key? key, required this.novel}) : super(key: key);

  @override
  _NovelBookmarkButtonState createState() => _NovelBookmarkButtonState();
}

class _NovelBookmarkButtonState extends State<NovelBookmarkButton> {
  Future<void> _toggle({bool private = false}) async {
    try {
      await toggleNovelBookmark(widget.novel, private: private);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(behavior: HitTestBehavior.opaque, onLongPress: () => _toggle(private: true),
      child: IconButton(
        isSelected: widget.novel.isBookmarked,
        tooltip: widget.novel.isBookmarked ? I18n.of(context).remove_bookmark : I18n.of(context).bookmark,
        icon: widget.novel.isBookmarked
            ? Icon(Apple.CupertinoIcons.bookmark_fill,
                color: Theme.of(context).textTheme.bodySmall!.color)
            : Icon(Apple.CupertinoIcons.bookmark,
                color: Theme.of(context).textTheme.bodySmall!.color),
        onPressed: _toggle,
      ),
    );
  }
}


Future<void> toggleNovelBookmark(Novel novel, {bool private = false}) async {
  if (novel.isBookmarked) {
    await apiClient.postNovelBookmarkDelete(novel.id);
    novel.isBookmarked = false;
    HapticUtil.light();
  } else {
    await apiClient.postNovelBookmarkAdd(novel.id, private || userSetting.defaultPrivateLike ? "private" : "public");
    novel.isBookmarked = true;
    if (private) { HapticUtil.heavy(); } else { HapticUtil.medium(); }
  }
}
