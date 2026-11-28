import 'package:pixez/i18n.dart';
import 'package:pixez/component/nsfw_artwork.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'dart:io';
import 'package:pixez/page/picture/artwork_edge_back.dart';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path/path.dart';

class PhotoZoomPage extends StatefulWidget {
  final int index;
  final Illusts illusts;
  final IllustStore illustStore;

  const PhotoZoomPage({
    Key? key,
    required this.index,
    required this.illusts,
    required this.illustStore,
  }) : super(key: key);

  @override
  _PhotoZoomPageState createState() => _PhotoZoomPageState();
}

class _PhotoZoomPageState extends State<PhotoZoomPage> {
  late Illusts _illusts;
  int _index = 0;
  late final _pages = PageController(initialPage: widget.index);
  bool _toolsVisible = true;
  bool _zoomed = false;
  void _onScale(PhotoViewScaleState state) {
    final zoomed = state != PhotoViewScaleState.initial;
    if (mounted && _zoomed != zoomed) setState(() => _zoomed = zoomed);
  }
  PhotoViewScaleState _cycle(PhotoViewScaleState state) =>
      state == PhotoViewScaleState.initial ? PhotoViewScaleState.covering : PhotoViewScaleState.initial;
  void _toggleTools(BuildContext context, TapUpDetails details, PhotoViewControllerValue value) {
    if (usesAppleControls(context)) setState(() => _toolsVisible = !_toolsVisible);
  }

  @override
  void initState() {
    _loadSource = userSetting.zoomQuality == 1;
    _illusts = widget.illusts;
    _index = widget.index;
    nowUrl = _imageUrlAt(_index);

    super.initState();
    initCache();
  }

  String _imageUrlAt(int index) {
    final large = _illusts.pageCount == 1
        ? _illusts.imageUrls.large
        : _illusts.metaPages[index].imageUrls?.large ?? _illusts.imageUrls.large;
    return _loadSource ? _illusts.originalImageUrlAt(index) ?? large : large;
  }

  @override
  void dispose() {
    if (_fullScreen)
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    _pages.dispose();
    super.dispose();
  }

  initCache() async {
    final url = nowUrl;
    var fileInfo = await pixivCacheManager!.getFileFromCache(url);
    if (mounted && nowUrl == url)
      setState(() {
        shareShow = fileInfo != null;
      });
  }

  @override
  Widget build(BuildContext context) {
    return ArtworkEdgeBack(child: Builder(
      builder: (context) {
        if (_illusts.pageCount == 1) {
          final url = _imageUrlAt(0);
          return Scaffold(
            extendBody: true,
            extendBodyBehindAppBar: true,
            backgroundColor: Colors.black,
            bottomNavigationBar: _buildBottom(context),
            body: NsfwArtwork(_illusts, child: Container(
              child: PhotoView(
                scaleStateChangedCallback: _onScale, scaleStateCycle: _cycle,
                onTapUp: _toggleTools,
                filterQuality: FilterQuality.high,
                initialScale: PhotoViewComputedScale.contained,
                heroAttributes: PhotoViewHeroAttributes(tag: url),
                imageProvider: PixivProvider.url(url),
                loadingBuilder: (context, event) => _buildLoading(event),
              ),
            )),
          );
        } else {
          return Scaffold(
            extendBody: true,
            bottomNavigationBar: _buildBottom(context),
            extendBodyBehindAppBar: true,
            backgroundColor: Colors.black,
            body: NsfwArtwork(_illusts, child: ScrollConfiguration(
              // Flutter excludes mouse from dragDevices by default (#1308).
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.stylus,
                  PointerDeviceKind.invertedStylus,
                  PointerDeviceKind.trackpad,
                  PointerDeviceKind.mouse,
                },
              ),
              child: PhotoViewGallery.builder(
                scaleStateChangedCallback: _onScale,
                scrollPhysics: const BouncingScrollPhysics(),
                pageController: _pages,
                builder: (BuildContext context, int index) {
                  final url = _imageUrlAt(index);
                  return PhotoViewGalleryPageOptions(
                    scaleStateCycle: _cycle,
                    onTapUp: _toggleTools,
                    imageProvider: PixivProvider.url(url),
                    initialScale: PhotoViewComputedScale.contained,
                    heroAttributes: PhotoViewHeroAttributes(tag: url),
                    filterQuality: FilterQuality.high,
                  );
                },
                itemCount: _illusts.metaPages.length,
                onPageChanged: (index) async {
                  nowUrl = _imageUrlAt(index);
                  setState(() {
                    _index = index;
                    _zoomed = false;
                    shareShow = false;
                  });
                  var file = await pixivCacheManager!.getFileFromCache(
                    nowUrl,
                  );
                  if (file != null && mounted && index == _index)
                    setState(() {
                      shareShow = true;
                    });
                },
                loadingBuilder: (context, event) => _buildLoading(event),
              ),
            )),
          );
        }
      },
    ));
  }

  String nowUrl = "";

  bool show = false;
  bool shareShow = false;
  bool _loadSource = false;
  bool _fullScreen = false;

  Widget _buildBottom(BuildContext context) => IgnorePointer(
    ignoring: !_toolsVisible, child: AnimatedOpacity(opacity: _toolsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 190), child: _toolbar(context)));

  Widget _group(BuildContext context, List<Widget> children) {
    final row = Row(mainAxisSize: MainAxisSize.min, children: children);
    if (!usesAppleControls(context)) return row;
    return DecoratedBox(decoration: const ShapeDecoration(color: Colors.black54, shape: StadiumBorder()),
      child: IPadSurface(darkGlass: true, child: Padding(padding: EdgeInsets.symmetric(horizontal: isIPhone ? 2 : 12, vertical: 2), child: row)));
  }

  Widget _toolbar(BuildContext context) {
    if (_fullScreen) {
      return SafeArea(top: false, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        if (_zoomed || _illusts.pageCount > 1) Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: _pageIndicator(context))),
        _group(context, [IconButton(
          onPressed: () {
            setState(() => _fullScreen = false);
            SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
          },
          icon: const Icon(Icons.fullscreen_exit, color: Colors.white),
        )]),
      ]));
    }
    return SafeArea(top: false, minimum: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_zoomed || _illusts.pageCount > 1) _pageIndicator(context),
        const SizedBox(height: 4),
        Center(child: _group(context, [
                IconButton(
                  icon: Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () async {
                    Navigator.of(context).pop();
                  },
                ),
                IconButton(
                  icon: Icon(Icons.fullscreen, color: Colors.white),
                  onPressed: () {
                    setState(() {
                      _fullScreen = true;
                    });
                    SystemChrome.setEnabledSystemUIMode(
                      SystemUiMode.manual,
                      overlays: [],
                    );
                  },
                ),
                GestureDetector(
                  child: IconButton(
                    icon: Icon(Icons.save_alt, color: Colors.white),
                    onPressed: () {
                      if (_illusts.metaPages.isNotEmpty)
                        saveStore.saveImage(widget.illusts, index: _index);
                      else
                        saveStore.saveImage(widget.illusts);
                      if (userSetting.starAfterSave &&
                          (widget.illustStore.state == 0)) {
                        widget.illustStore.star(
                          restrict: userSetting.defaultPrivateLike
                              ? "private"
                              : "public",
                        );
                      }
                    },
                  ),
                  onLongPress: () async {
                    HapticUtil.heavy();
                    if (_illusts.metaPages.isNotEmpty)
                      saveStore.saveImage(widget.illusts, index: _index);
                    else
                      saveStore.saveImage(widget.illusts);
                  },
                ),
                AnimatedOpacity(
                  opacity: shareShow ? 1 : 0.5,
                  duration: Duration(milliseconds: 500),
                  child: Builder(
                    builder: (context) {
                      return IconButton(
                        icon: Icon(Icons.share, color: Colors.white),
                        onPressed: () async {
                          var file = await pixivCacheManager!.getFileFromCache(
                            nowUrl,
                          );
                          if (file != null) {
                            String targetPath = join(
                              (await getTemporaryDirectory()).path,
                              "share_cache",
                              basenameWithoutExtension(file.file.path) +
                                  (nowUrl.endsWith(".png") ? ".png" : ".jpg"),
                            );
                            File targetFile = new File(targetPath);
                            if (!targetFile.existsSync()) {
                              targetFile.createSync(recursive: true);
                            }
                            file.file.copySync(targetPath);
                            final box =
                                context.findRenderObject() as RenderBox?;
                            SharePlus.instance.share(
                              ShareParams(
                                files: [XFile(targetPath)],
                                sharePositionOrigin:
                                    box!.localToGlobal(Offset.zero) & box.size,
                              ),
                            );
                          } else {
                            BotToast.showText(text: "can not find image cache");
                          }
                        },
                      );
                    },
                  ),
                ),
                IconButton(
                  icon: Icon(
                    !_loadSource ? Icons.hd_outlined : Icons.hd,
                    color: Colors.white,
                  ),
                  onPressed: () {
                    setState(() {
                      _loadSource = !_loadSource;
                      nowUrl = _imageUrlAt(_index);
                      shareShow = false;
                    });
                    initCache();
                  },
                ),
              ])),
      ]));
  }

  Widget _pageIndicator(BuildContext context) => _group(context, [
                if (!_zoomed && widget.illusts.pageCount > 1 && widget.illusts.pageCount <= 8)
                  for (int page = 0; page < widget.illusts.pageCount; page++)
                    Semantics(
                      label: '${page + 1} / ${widget.illusts.pageCount}', button: true, selected: page == _index,
                      child: InkWell(
                        onTap: () => _pages.jumpToPage(page),
                        child: SizedBox(width: 36, height: 44, child: Center(
                          child: AnimatedContainer(duration: const Duration(milliseconds: 140),
                            width: page == _index ? 15 : 5, height: 5,
                            decoration: BoxDecoration(color: page == _index ? Colors.white : Colors.white54,
                              borderRadius: BorderRadius.circular(5))))))),
                if (_zoomed) Padding(padding: const EdgeInsetsDirectional.only(start: 10), child: Text(I18n.of(context).double_tap_reset, style: const TextStyle(color: Colors.white))),
                if (_zoomed || widget.illusts.pageCount == 1 || widget.illusts.pageCount > 8)
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Text("${_index + 1}/${widget.illusts.pageCount}", style: const TextStyle(color: Colors.white))),
              ]);
  Center _buildLoading(ImageChunkEvent? event) {
    double value = event == null || event.expectedTotalBytes == null
        ? 0
        : event.cumulativeBytesLoaded / event.expectedTotalBytes!;
    if (value == 1.0) {
      Future.delayed(Duration(milliseconds: 500), () {
        if (mounted) {
          setState(() {
            shareShow = true;
          });
        }
      });
    }
    return Center(
      child: Container(
        width: 20.0,
        height: 20.0,
        child: CircularProgressIndicator(value: value),
      ),
    );
  }
}
