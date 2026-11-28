import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/page/picture/artwork_edge_extension.dart';
import 'package:pixez/component/glass_sheet.dart';
import 'package:pixez/page/picture/artwork_action_menu.dart';
import 'package:pixez/er/illust_cacher.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/component/nsfw_artwork.dart';
import 'package:pixez/component/ipad_surface.dart';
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

import 'package:bot_toast/bot_toast.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/ban_page.dart';
import 'package:pixez/component/common_back_area.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/star_icon.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/ban_tag.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_about_store.dart';
import 'package:pixez/page/picture/illust_detail_content.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/picture/picture_list_page.dart';
import 'package:pixez/page/picture/tag_for_illust_page.dart';
import 'package:pixez/page/picture/ugoira_loader.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/user/user_store.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class IllustRowPage extends StatefulWidget {
  final int id;
  final String? heroString;
  final IllustStore? store;
  final GestureDragEndCallback? onHorizontalDragEnd;

  const IllustRowPage({
    Key? key,
    required this.id,
    this.heroString,
    this.store,
    this.onHorizontalDragEnd,
  }) : super(key: key);

  @override
  _IllustRowPageState createState() => _IllustRowPageState();
}

class _IllustRowPageState extends State<IllustRowPage>
    with AutomaticKeepAliveClientMixin {
  UserStore? userStore;
  late IllustStore _illustStore;
  late IllustAboutStore _aboutStore;
  late ScrollController _scrollController;
  late EasyRefreshController _refreshController;
  bool tempView = false;
  @override
  void initState() {
    _refreshController = EasyRefreshController(
      controlFinishLoad: true,
      controlFinishRefresh: true,
    );
    _scrollController = ScrollController();
    _illustStore = widget.store ?? IllustStore(widget.id, null);
    _illustStore.fetch();
    _aboutStore = IllustAboutStore(widget.id, _refreshController);
    super.initState();
  }

  @override
  void didUpdateWidget(covariant IllustRowPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      _illustStore = widget.store ?? IllustStore(widget.id, null);
      _illustStore.fetch();
      _aboutStore = IllustAboutStore(widget.id, _refreshController);
      LPrinter.d("state change");
    }
  }

  void _loadAbout() {
    if (mounted &&
        _scrollController.hasClients &&
        _aboutStore.illusts.isEmpty &&
        !_aboutStore.fetching)
      _aboutStore.next();
  }

  Future<void> _autoBookmarkAfterSave(Illusts illust) async {
    if (!userSetting.starAfterSave) {
      return;
    }
    final targetStore = illust.id == _illustStore.id
        ? _illustStore
        : IllustStore(illust.id, illust);
    if (targetStore.state == 0) {
      await targetStore.star(
        restrict: userSetting.defaultPrivateLike ? "private" : "public",
      );
      try {
        final targetIllust = _aboutStore.illusts.firstWhere(
          (e) => e.id == illust.id,
        );
        targetIllust.isBookmarked = true;
        if (mounted) {
          setState(() {});
        }
      } catch (e) {}
    }
  }

  @override
  void dispose() {
    _illustStore.dispose();
    _scrollController.dispose();
    _refreshController.dispose();
    super.dispose();
  }

  Widget _buildAppbar() {
    return Column(
      children: [
        Container(height: MediaQuery.of(context).padding.top),
        Container(
          padding: EdgeInsetsDirectional.only(end: isIPhone ? 8 : 0),
          child: Row(
            mainAxisSize: MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const CommonBackArea(glass: false),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_illustStore.illusts case final artwork?)
                    ArtworkActionMenu(artwork: artwork, selectPages: () => _showMutiChoiceDialog(artwork, context)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      extendBody: true,
      // appBar: AppBar(
      //   elevation: 0.0,
      //   // iconTheme: IconTheme.of(context).copyWith(color: Theme.of(context).textTheme!.bodyText1!.color),
      //   backgroundColor: Colors.transparent,
      //   actions: [
      //     IconButton(
      //         icon: Icon(Icons.more_vert),
      //         onPressed: () {
      //           buildShowModalBottomSheet(context, _illustStore.illusts!);
      //         })
      //   ],
      // ),
      extendBodyBehindAppBar: true,
      floatingActionButton: GestureDetector(
        onLongPress: () {
          _showBookMarkTag();
        },
        onHorizontalDragEnd: (details) {
          if (widget.onHorizontalDragEnd != null) {
            widget.onHorizontalDragEnd!(details);
          }
        },
        child: Observer(
          builder: (context) {
            return Visibility(
              visible: _illustStore.errorMessage == null,
              child: GalleryFavoriteButton(
                heroTag: widget.id,
                backgroundColor: Colors.white,
                onPressed: () async {
                  if (userSetting.saveAfterStar && (_illustStore.state == 0)) {
                    saveStore.saveImage(_illustStore.illusts!);
                  }
                  final List<String>? tags;
                  if (userSetting.autoTagWhenStar) {
                    final filters = [RegExp(r"\d+users入り")];
                    tags = _illustStore.illusts!.tags
                        .map((tag) => tag.name)
                        .where(
                          (tag) => !filters.any((regex) => regex.hasMatch(tag)),
                        )
                        .toList();
                  } else {
                    tags = null;
                  }
                  bool success = await _illustStore.star(
                    restrict:
                        userSetting.defaultPrivateLike ? "private" : "public",
                    tags: tags,
                  );
                  if (success && userSetting.followAfterStar) {
                    bool followSuccess = await _illustStore.followAfterStar();
                    if (followSuccess) {
                      userStore?.isFollow = true;
                      BotToast.showText(
                        text:
                            "${_illustStore.illusts!.user.name} ${I18n.of(context).followed}",
                      );
                    }
                  }
                },
                child: Observer(
                  builder: (_) {
                    return StarIcon(state: _illustStore.state);
                  },
                ),
              ),
            );
          },
        ),
      ),
      body: Observer(
        builder: (_) {
          if (!tempView)
            for (var i in muteStore.banillusts) {
              if (i.illustId == widget.id.toString()) {
                return BanPage(
                  name: "${I18n.of(context).illust}\n${i.name}\n",
                  onPressed: () {
                    setState(() {
                      tempView = true;
                    });
                  },
                );
              }
            }
          if (!tempView && _illustStore.illusts != null) {
            for (var j in muteStore.banUserIds) {
              if (j.userId == _illustStore.illusts!.user.id.toString()) {
                return BanPage(
                  name: "${I18n.of(context).painter}\n${j.name}\n",
                  onPressed: () {
                    setState(() {
                      tempView = true;
                    });
                  },
                );
              }
            }
            for (var t in muteStore.banTags) {
              for (var t1 in _illustStore.illusts!.tags) {
                if (t.name == t1.name)
                  return BanPage(
                    name: "${I18n.of(context).tag}\n${t.name}\n",
                    onPressed: () {
                      setState(() {
                        tempView = true;
                      });
                    },
                  );
              }
            }
          }
          return Container(
            child: Stack(
              children: [
                LayoutBuilder(builder: (context, box) => Observer(builder: (_) => _buildContent(context, _illustStore.illusts, box.maxWidth))),
                _buildAppbar(),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget colorText(String text, BuildContext context) => SelectionArea(
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.secondary),
    ),
  );

  ScrollController scrollController = ScrollController();



  Widget _buildContent(BuildContext context, Illusts? data, double width) {
    if (_illustStore.errorMessage != null) return _buildErrorContent(context);
    if (data == null)
      return Container(
        child: Center(
          child: CircularProgressIndicator(
            color: Theme.of(context).colorScheme.secondary,
          ),
        ),
      );
    final expectWidth = (width * .62 + userSetting.dragStartX).clamp(300.0, width - 300);
    final radio = (data.height.toDouble() / data.width);
    final screenHeight = MediaQuery.of(context).size.height;
    final height = (radio * expectWidth);
    final centerType = !isIPhone && height <= screenHeight;
    if (userStore == null) userStore = UserStore(data.user.id, null, data.user);
    final dividerWidth = 28.0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        FocusManager.instance.primaryFocus?.unfocus();
      },
      child: Observer(
        builder: (context) {
          return Container(
            child: Stack(
              children: [
                Row(
                  children: [
                    Container(
                      width: expectWidth,
                      child: CustomScrollView(
                        slivers: [
                          if (isIPhone && data.width > data.height)
                            SliverToBoxAdapter(child: ArtworkEdgeExtension(data, 0, top: true, height: View.of(context).viewPadding.top / View.of(context).devicePixelRatio)),
                          for (final sliver in _buildPhotoList(data, centerType, height))
                            if (isIPhone && data.width > data.height)
                              SliverPadding(padding: EdgeInsets.only(left: MediaQuery.viewPaddingOf(context).left), sliver: sliver)
                            else sliver,
                          if (isIPhone)
                            SliverToBoxAdapter(child: ArtworkEdgeExtension(data, data.metaPages.isEmpty ? 0 : data.metaPages.length - 1, top: false, height: ArtworkEdgeExtension.bottomExtent)),
                          SliverToBoxAdapter(
                            child: Container(
                              height: MediaQuery.of(context).padding.bottom,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Container(
                        color: Theme.of(context).cardColor,
                        child: EasyRefresh(
                          footer: PixezDefault.relatedFooter,
                          controller: _refreshController,
                          onLoad: () {
                            _aboutStore.next();
                          },
                          child: CustomScrollView(
                            key: PageStorageKey((data.id, 'details')),
                            controller: _scrollController,
                            slivers: [
                              SliverToBoxAdapter(
                                child: Container(
                                  height: MediaQuery.of(context).padding.top,
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: IllustDetailContent(
                                  illusts: data,
                                  userStore: userStore,
                                  illustStore: _illustStore,
                                  loadAbout: () {
                                    _loadAbout();
                                  },
                                ),
                              ),
                              _buildRecom(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Container(width: expectWidth - (dividerWidth * 0.5)),
                    GestureDetector(
                      onTap: () {},
                      onHorizontalDragUpdate: (details) {
                        userSetting.setDragStartX((expectWidth + details.delta.dx - width * .62).clamp(300 - width * .62, width * .38 - 300));
                      },
                      behavior: HitTestBehavior.translucent,
                      child: Container(width: dividerWidth),
                    ),
                    Spacer(),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  SliverGrid _buildRecom() {
    return SliverGrid(
      delegate: SliverChildBuilderDelegate((BuildContext context, int index) {
        var list = _aboutStore.illusts
            .map((element) => IllustStore(element.id, element))
            .toList();
        return InkWell(
          onTap: () {
            HapticUtil.selectionClick();
            Leader.push(
              context,
              PictureListPage(
                iStores: list,
                lightingStore: null,
                store: list[index],
              ),
            );
          },
          onLongPress: () async {
            HapticUtil.heavy();
            final illust = _aboutStore.illusts[index];
            saveStore.saveImage(illust);
            await _autoBookmarkAfterSave(illust);
          },
          child: NsfwArtwork.preview(_aboutStore.illusts[index], buildPreview: (mask) => PixivImage(
            _aboutStore.illusts[index].imageUrls.squareMedium,
            enableMemoryCache: false, fadeProcessedImage: true,
            placeWidget: const SizedBox.expand(),
            loadedImageBuilder: mask,
          )),
        );
      }, childCount: _aboutStore.illusts.length),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
      ),
    );
  }

  List<Widget> _buildPhotoList(Illusts data, bool centerType, double height) {
    return [
      if (data.type == "ugoira")
        SliverToBoxAdapter(
          child: NullHero(
            tag: widget.heroString,
            child: NsfwArtwork(data, child: UgoiraLoader(id: widget.id, illusts: data)),
          ),
        ),
      if (data.type != "ugoira")
        data.pageCount == 1
            ? (centerType
                  ? SliverFillRemaining(child: _buildPicture(data, height))
                  : SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        return _buildPicture(data, height);
                      }, childCount: 1),
                    ))
            : SliverList(
                delegate: SliverChildBuilderDelegate((
                  BuildContext context,
                  int index,
                ) {
                  return InkWell(
                    onLongPress: () {
                      _pressSave(data, index);
                    },
                    onTap: () {
                      Leader.push(
                        context,
                        PhotoZoomPage(
                          index: index,
                          illusts: data,
                          illustStore: _illustStore,
                        ),
                      );
                    },
                    child: NsfwArtwork(data, page: index, child: _buildIllustsItem(index, data, height)),
                  );
                }, childCount: data.metaPages.length),
              ),
    ];
  }

  Widget _buildPicture(Illusts data, double height) {
    return Center(
      child: Builder(
        builder: (BuildContext context) {
          String url = data.illustDetailUrl;
          if (data.type == "manga") {
            url = data.managaDetailUrl;
          }
          final previewUrl = widget.heroString == null ? data.imageUrls.medium : data.cardPreviewUrl;
                  final placeWidget = SizedBox(height: height);
          return InkWell(
            onLongPress: () {
              _pressSave(data, 0);
            },
            onTap: () {
              Leader.push(
                context,
                PhotoZoomPage(
                  index: 0,
                  illusts: data,
                  illustStore: _illustStore,
                ),
              );
            },
            child: NsfwArtwork(data, child: NullHero(
              tag: widget.heroString,
              child: PixivImage(
                url,
                fade: false,
                width: MediaQuery.of(context).size.width,
                placeWidget: (url != previewUrl)
                    ? PixivImage(
                        previewUrl,
                                height: height, fit: BoxFit.contain,
                        width: MediaQuery.of(context).size.width,
                        placeWidget: placeWidget,
                        fade: false,
                      )
                    : placeWidget,
              ),
            )),
          );
        },
      ),
    );
  }

  Center _buildErrorContent(BuildContext context) {
    return Center(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Text(I18n.of(context).failed, style: Theme.of(context).textTheme.titleMedium),
          ),
          Text('${_illustStore.errorMessage}', maxLines: 5),
          ElevatedButton(
            onPressed: () {
              _illustStore.fetch();
            },
            child: Text(I18n.of(context).refresh),
          ),
        ],
      ),
    );
  }

  Widget _buildIllustsItem(int index, Illusts illust, double height) {
    if (index == 0) {
      final manga = illust.type == 'manga';
      final url = manga ? illust.managaDetailImageUrl(0) : illust.illustDetailImageUrl(0);
      final preview = widget.heroString == null
          ? illust.metaPages.first.imageUrls!.medium : illust.cardPreviewUrl;
      final placeholder = SizedBox(height: height);
      return NullHero(tag: widget.heroString, child: PixivImage(url, fade: false,
        cacheHeaderData: PixEzCacheHeaderData(key: '${illust.id}_0',
          quality: IllustQualityExtension.fromValue(manga ? userSetting.mangaQuality : userSetting.pictureQuality)),
        placeWidget: preview == url ? placeholder : PixivImage(preview,
          height: height, fit: BoxFit.contain, fade: false, placeWidget: placeholder),
      ));
    }
    if (illust.type == "manga") {
      String url = illust.managaDetailImageUrl(index);
      return PixivImage(
        url,
        fade: false,
        width: MediaQuery.of(context).size.width,
        placeWidget: Container(
          height: height,
          child: Center(
            child: Text(
              '$index',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
        ),
      );
    }
    return PixivImage(
            illust.illustDetailImageUrl(index),
            fade: false,
            placeWidget: Container(
              height: 150,
              child: Center(
                child: Text(
                  '$index',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
            ),
          );
  }

  Future _longPressTag(BuildContext context, Tags f) async {
    switch (await showDialog(
      context: context,
      builder: (BuildContext context) {
        return GlassChoiceDialog(
          title: Text(f.name),
          children: <Widget>[
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 0);
              },
              child: Text(I18n.of(context).ban),
            ),
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 1);
              },
              child: Text(I18n.of(context).bookmark),
            ),
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 2);
              },
              child: Text(I18n.of(context).copy),
            ),
          ],
        );
      },
    )) {
      case 0:
        {
          muteStore.insertBanTag(
            BanTagPersist(name: f.name, translateName: f.translatedName ?? ""),
          );
        }
        break;
      case 1:
        {
          bookTagStore.bookTag(f.name);
        }
        break;
      case 2:
        {
          HapticUtil.light();
          await Clipboard.setData(ClipboardData(text: f.name));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: Duration(seconds: 1),
              content: Text(I18n.of(context).copied_to_clipboard),
            ),
          );
        }
    }
  }

  Widget buildRow(BuildContext context, Tags f) {
    return GestureDetector(
      onLongPress: () async {
        HapticUtil.heavy();
        await _longPressTag(context, f);
      },
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) {
              return ResultPage(
                word: f.name,
                translatedName: f.translatedName ?? "",
              );
            },
          ),
        );
      },
      child: RichText(
        textAlign: TextAlign.center,
        text: TextSpan(
          text: "#${f.name}",
          children: [
            TextSpan(text: " ", style: Theme.of(context).textTheme.bodySmall),
            TextSpan(
              text: "${f.translatedName ?? "~"}",
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          style: Theme.of(context).textTheme.bodySmall!.copyWith(
            color: Theme.of(context).colorScheme.secondary,
          ),
        ),
      ),
    );
  }

  Widget _buildNameAvatar(BuildContext context, Illusts illust) {
    if (userStore == null)
      userStore = UserStore(illust.user.id, null, illust.user);
    return Observer(
      builder: (_) {
        Future.delayed(Duration(seconds: 2), () {
          _loadAbout();
        });
        return Row(
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Padding(
              child: GestureDetector(
                onLongPress: () {
                  userStore!.follow();
                },
                child: Container(
                  height: 70,
                  width: 70,
                  child: Stack(
                    children: <Widget>[
                      Center(
                        child: SizedBox(
                          height: 70,
                          width: 70,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: userStore!.isFollow
                                  ? Colors.yellow
                                  : Theme.of(context).colorScheme.secondary,
                            ),
                          ),
                        ),
                      ),
                      Center(
                        child: Hero(
                          tag:
                              illust.user.profileImageUrls.medium +
                              this.hashCode.toString(),
                          child: PainterAvatar(
                            url: illust.user.profileImageUrls.medium,
                            id: illust.user.id,
                            onTap: () async {
                              await Leader.push(
                                context,
                                UsersPage(
                                  id: illust.user.id,
                                  userStore: userStore,
                                  heroTag: this.hashCode.toString(),
                                ),
                              );
                              _illustStore.illusts!.user.isFollowed =
                                  userStore!.isFollow;
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              padding: EdgeInsets.all(8.0),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(8.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: <Widget>[
                    SelectionArea(
                      child: Text(
                        illust.title,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.secondary,
                        ),
                      ),
                    ),
                    Container(height: 4.0),
                    Hero(
                      tag: illust.user.name + this.hashCode.toString(),
                      child: SelectionArea(
                        child: Text(
                          illust.user.name,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ),
                    Text(
                      illust.createDate.toShortTime(),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _pressSave(Illusts illust, int index) async {
    HapticUtil.heavy();
    if (userSetting.illustDetailSaveSkipLongPress) {
      saveStore.saveImage(illust, index: index);
      await _autoBookmarkAfterSave(illust);
      return;
    }
    showGlassSheet(
      context: context,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (c1) {
        return Container(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              illust.metaPages.isNotEmpty
                  ? ListTile(
                      title: Text(I18n.of(context).muti_choice_save),
                      leading: Icon(Icons.save),
                      onTap: () async {
                        Navigator.of(context).pop();
                        _showMutiChoiceDialog(illust, context);
                      },
                    )
                  : Container(),
              ListTile(
                leading: Icon(Icons.save_alt),
                onTap: () async {
                  Navigator.of(context).pop();
                  saveStore.saveImage(illust, index: index);
                  await _autoBookmarkAfterSave(illust);
                },
                onLongPress: () async {
                  Navigator.of(context).pop();
                  saveStore.saveImage(illust, index: index);
                  await _autoBookmarkAfterSave(illust);
                },
                title: Text(I18n.of(context).save),
              ),
              ListTile(
                leading: Icon(Icons.cancel),
                onTap: () => Navigator.of(context).pop(),
                title: Text(I18n.of(context).cancel),
              ),
              Container(height: MediaQuery.of(c1).padding.bottom),
            ],
          ),
        );
      },
    );
  }

  Future _showMutiChoiceDialog(Illusts illust, BuildContext context) async {
    List<bool> indexs = [];
    bool allOn = false;
    for (int i = 0; i < illust.metaPages.length; i++) {
      indexs.add(false);
    }
    final result = await showGlassSheet(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16.0)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.8,
                child: Column(
                  children: [
                    Container(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(illust.title),
                      ),
                    ),
                    Expanded(
                      child: GridView.builder(
                        itemBuilder: (context, index) {
                          final data = illust.metaPages[index];
                          return Container(
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: InkWell(
                                onTap: () {
                                  setDialogState(() {
                                    indexs[index] = !indexs[index];
                                  });
                                },
                                onLongPress: () {
                                  Leader.push(
                                    context,
                                    PhotoZoomPage(
                                      index: index,
                                      illusts: illust,
                                      illustStore: _illustStore,
                                    ),
                                  );
                                },
                                child: Stack(
                                  children: [
                                    NsfwArtwork(illust, page: index, child: PixivImage(
                                      data.imageUrls!.squareMedium,
                                      placeWidget: Container(
                                        child: Center(
                                          child: Text(index.toString()),
                                        ),
                                      ),
                                    )),
                                    Align(
                                      alignment: Alignment.bottomRight,
                                      child: Visibility(
                                        visible: indexs[index],
                                        child: Padding(
                                          padding: const EdgeInsets.all(4.0),
                                          child: Icon(
                                            Icons.check_circle,
                                            color: Colors.green,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                        itemCount: illust.metaPages.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                        ),
                      ),
                    ),
                    ListTile(
                      leading: Icon(
                        !allOn
                            ? Icons.check_circle_outline
                            : Icons.check_circle,
                      ),
                      title: Text(I18n.of(context).all),
                      onTap: () {
                        allOn = !allOn;
                        for (var i = 0; i < indexs.length; i++) {
                          indexs[i] = allOn;
                        }
                        setDialogState(() {});
                      },
                    ),
                    ListTile(
                      leading: Icon(Icons.save),
                      title: Text(I18n.of(context).save),
                      onTap: () {
                        Navigator.of(context).pop("OK");
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    switch (result) {
      case "OK":
        {
          saveStore.saveChoiceImage(illust, indexs);
        }
    }
  }

  Future<void> _showBookMarkTag() async {
    HapticUtil.heavy();
    final result = await Leader.pushWithScaffold(
      context,
      TagForIllustPage(id: widget.id),
    );
    if (result is Map) {
      LPrinter.d(result);
      String restrict = result['restrict'];
      List<String>? tags = result['tags'];
      _illustStore.star(restrict: restrict, tags: tags, force: true);
    }
  }

  @override
  bool get wantKeepAlive => false;
}
