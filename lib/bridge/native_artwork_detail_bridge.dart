import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:pixez/bridge/native_feed_bridge.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/hoster.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/models/ban_illust_id.dart';
import 'package:pixez/models/ban_tag.dart';
import 'package:pixez/models/board_info.dart';
import 'package:pixez/models/comment_response.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_persist.dart';
import 'package:pixez/models/illust_series_with_id_model.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/models/spotlight_response.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/models/user_preview.dart';
import 'package:pixez/models/watchlist_manga_model.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/network/demo_catalog.dart';
import 'package:pixez/network/network_mode.dart';
import 'package:pixez/network/oauth_client.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:pixez/page/history/history_store.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/report/report_items_page.dart';
import 'package:pixez/page/search/estimated_popularity.dart';
import 'package:pixez/page/soup/soup_store.dart';

/// Handles all method-channel calls for native `ArtworkDetailViewController`,
/// `ArtworkZoomViewController`, `UserProfileViewController`,
/// `SpotlightArticleViewController`, and `HistoryViewController` over
/// `pixez/artworkDetail`.
class NativeArtworkDetailBridge {
  static const MethodChannel _channel = MethodChannel('pixez/artworkDetail');
  static const MethodChannel _rootShellChannel = MethodChannel('pixez/rootShell');
  static BuildContext? _activeContext;
  static bool _installed = false;
  static final Map<int, Set<GlobalKey>> _cardAnchorKeys = <int, Set<GlobalKey>>{};

  static void attach(BuildContext context) {
    _activeContext = context;
    if (!Platform.isIOS || _installed) return;
    _installed = true;
    _channel.setMethodCallHandler(_handleCall);
  }

  static void registerCardAnchor(int id, GlobalKey key) {
    if (!Platform.isIOS) return;
    (_cardAnchorKeys[id] ??= <GlobalKey>{}).add(key);
  }

  static void unregisterCardAnchor(int id, GlobalKey key) {
    final set = _cardAnchorKeys[id];
    if (set == null) return;
    set.remove(key);
    if (set.isEmpty) {
      _cardAnchorKeys.remove(id);
    }
  }

  static bool _isContextVisibleOnRoute(
    BuildContext ctx,
    ModalRoute<dynamic>? activeRoute,
  ) {
    if (!ctx.mounted) return false;
    if (activeRoute != null && ModalRoute.of(ctx) != activeRoute) {
      return false;
    }
    var hidden = false;
    ctx.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) {
        hidden = true;
        return false;
      }
      return true;
    });
    return !hidden;
  }

  static Map<String, double>? _measureAnchorKey(
    GlobalKey key,
    ModalRoute<dynamic>? activeRoute,
  ) {
    final ctx = key.currentContext;
    if (ctx == null || !_isContextVisibleOnRoute(ctx, activeRoute)) return null;
    final render = ctx.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) return null;
    final size = render.size;
    if (size.width < 10 || size.height < 10) return null;
    final topLeft = render.localToGlobal(Offset.zero);
    final screen = MediaQuery.maybeSizeOf(ctx);
    if (screen != null) {
      const margin = 48.0;
      if (topLeft.dx + size.width < -margin ||
          topLeft.dx > screen.width + margin ||
          topLeft.dy + size.height < -margin ||
          topLeft.dy > screen.height + margin) {
        return null;
      }
    }
    return <String, double>{
      'x': topLeft.dx,
      'y': topLeft.dy,
      'w': size.width,
      'h': size.height,
    };
  }

  static Map<String, Map<String, double>> _collectVisibleSourceRects(
    List<Illusts> sliced, {
    required int tappedId,
    GlobalKey? sourceKey,
  }) {
    final result = <String, Map<String, double>>{};
    final tappedCtx = sourceKey?.currentContext;
    final activeRoute =
        (tappedCtx != null && tappedCtx.mounted) ? ModalRoute.of(tappedCtx) : null;

    if (sourceKey != null) {
      final tappedRect = _measureAnchorKey(sourceKey, activeRoute);
      if (tappedRect != null) {
        result['$tappedId'] = tappedRect;
      }
    }

    for (final item in sliced) {
      final keyStr = '${item.id}';
      if (result.containsKey(keyStr)) continue;
      final candidates = _cardAnchorKeys[item.id];
      if (candidates == null || candidates.isEmpty) continue;
      for (final candidate in candidates) {
        final rect = _measureAnchorKey(candidate, activeRoute);
        if (rect != null) {
          result[keyStr] = rect;
          break;
        }
      }
    }
    return result;
  }

  /// Opens the native `ArtworkPagerViewController` directly from any Flutter
  /// card or list (Quick View, Search Results, Bookmarks, Novel/Series links,
  /// etc.), eliminating all legacy Flutter `IllustLightingPage` routes on iOS.
  static Future<void> openArtworkPager({
    required List<Illusts> illusts,
    required int initialIndex,
    GlobalKey? sourceKey,
    double? sourceCornerRadius,
  }) async {
    if (!Platform.isIOS || illusts.isEmpty) return;
    final clampedIndex = initialIndex.clamp(0, illusts.length - 1);
    // Serialize only a fast ±20 window around the tapped card so opening from deep
    // Search Results / QuickView lists is instant (zero Dart UI-thread hitch).
    const halfWindow = 20;
    final start = (clampedIndex - halfWindow).clamp(0, illusts.length - 1);
    final end = (clampedIndex + halfWindow + 1).clamp(start + 1, illusts.length);
    final sliced = illusts.sublist(start, end);
    final localIndex = clampedIndex - start;
    final sourceRects = _collectVisibleSourceRects(
      sliced,
      tappedId: sliced[localIndex].id,
      sourceKey: sourceKey,
    );
    final items = [
      for (final item in sliced) NativeFeedBridge.serializeArtwork(item),
    ];

    // Best-effort instant local disk cache lookup for the tapped card (and visible siblings)
    // so the native zoom anchor displays the exact artwork on frame 0 with zero blank flash.
    final cm = pixivCacheManager;
    if (cm != null && sourceRects.isNotEmpty) {
      final lookupFutures = <Future<void>>[];
      for (var i = 0; i < sliced.length; i++) {
        final map = items[i];
        if (map['imagePath'] != null) continue;
        final idStr = '${sliced[i].id}';
        if (i != localIndex && !sourceRects.containsKey(idStr)) continue;
        final url = map['imageUrl'];
        if (url is! String || url.isEmpty) continue;
        lookupFutures.add(() async {
          try {
            final info = await cm
                .getFileFromCache(url)
                .timeout(const Duration(milliseconds: 25));
            final path = info?.file.path;
            if (path != null && path.isNotEmpty) {
              map['imagePath'] = path;
            }
          } catch (_) {}
        }());
      }
      if (lookupFutures.isNotEmpty) {
        await Future.wait(lookupFutures);
      }
    }

    await _rootShellChannel.invokeMethod<void>('openArtworkPager', {
      'items': items,
      'initialIndex': localIndex,
      'nsfwMode': userSetting.nsfwDisplayMode.name,
      if (sourceRects.isNotEmpty) 'sourceRects': sourceRects,
      if (sourceCornerRadius != null) 'sourceCornerRadius': sourceCornerRadius,
    });
  }

  static Future<void> openSingleArtworkById(
    int id, {
    String title = '',
    String authorName = '',
    int authorId = 0,
    String? previewUrl,
  }) async {
    if (!Platform.isIOS) return;
    final cached = NativeFeedBridge.cachedIllust(id);
    if (cached != null) {
      await openArtworkPager(illusts: [cached], initialIndex: 0);
      return;
    }
    final local = previewUrl == null ? null : _localDemoAsset(previewUrl);
    await _rootShellChannel.invokeMethod<void>('openArtworkPager', {
      'items': [
        {
          'id': id,
          'title': title,
          'authorName': authorName,
          'authorId': authorId,
          if (local != null) 'imagePath': local,
          if (local == null && previewUrl != null && previewUrl.isNotEmpty)
            'imageUrl': previewUrl,
          'width': 1000,
          'height': 1000,
          'pageCount': 1,
          'isBookmarked': false,
          'isAI': false,
          'isUgoira': false,
          'isMuted': false,
          'isNsfw': false,
          'tags': const <String>[],
        },
      ],
      'initialIndex': 0,
      'nsfwMode': userSetting.nsfwDisplayMode.name,
    });
  }

  static Future<void> openSpotlightArticle(SpotlightArticle article) async {
    if (!Platform.isIOS) return;
    await _rootShellChannel.invokeMethod<void>(
      'openSpotlight',
      NativeFeedBridge.serializeSpotlight(article),
    );
  }

  static Future<void> openSpotlightByUrl(String url, {SpotlightArticle? spotlight}) async {
    if (!Platform.isIOS) return;
    if (spotlight != null) {
      await openSpotlightArticle(spotlight);
      return;
    }
    final parsedId = int.tryParse(
          Uri.tryParse(url)?.pathSegments.lastWhere(
                    (s) => s.isNotEmpty,
                    orElse: () => '',
                  ) ??
              '',
        ) ??
        0;
    await _rootShellChannel.invokeMethod<void>('openSpotlight', {
      'id': parsedId,
      'title': parsedId > 0 ? 'Pixivision #$parsedId' : 'Pixivision',
      'articleUrl': url,
    });
  }

  static Future<void> openUserProfile(int userId) async {
    if (!Platform.isIOS) return;
    await _rootShellChannel.invokeMethod<void>('openUserProfile', userId);
  }

  static Future<void> openMangaFeed() async {
    if (!Platform.isIOS) return;
    await _rootShellChannel.invokeMethod<void>('openMangaFeed');
  }

  static Future<void> openJobs() async {
    if (!Platform.isIOS) return;
    await _rootShellChannel.invokeMethod<void>('openJobs');
  }

  static Future<void> openSearchResult({
    required String word,
    String translatedName = '',
  }) async {
    if (!Platform.isIOS) return;
    final trimmed = word.trim();
    if (trimmed.isEmpty) return;
    await tagHistoryStore.insert(
      TagsPersist(name: trimmed, translatedName: translatedName),
    );
    await _rootShellChannel.invokeMethod<void>('openSearchResult', {
      'word': trimmed,
      if (translatedName.isNotEmpty) 'translatedName': translatedName,
    });
  }

  static Future<void> openLogin() async {
    if (!Platform.isIOS) return;
    await _rootShellChannel.invokeMethod<void>('openLogin');
  }

  static Future<void> openOOBE() async {
    if (!Platform.isIOS) return;
    await _rootShellChannel.invokeMethod<void>('openOOBE');
  }

  static Future<void> openWebView({
    required String url,
    String? title,
    bool isAuth = false,
  }) async {
    if (!Platform.isIOS) return;
    await _rootShellChannel.invokeMethod<void>('openWebView', {
      'url': url,
      if (title != null && title.isNotEmpty) 'title': title,
      'isAuth': isAuth,
    });
  }

  static Future<dynamic> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'resolveImage':
        final url = call.arguments;
        if (url is String && url.isNotEmpty) {
          final demoAsset = _localDemoAsset(url);
          if (demoAsset != null) return demoAsset;
          try {
            final file = await pixivCacheManager?.getSingleFile(
              url,
              headers: Hoster.header(url: url),
            );
            return file?.path;
          } catch (_) {
            return null;
          }
        }
        return null;

      case 'fetchComments':
        final id = call.arguments;
        if (id is int) return _fetchComments(id);
        return const <Map<String, Object?>>[];

      case 'fetchCommentCount':
        final id = call.arguments;
        if (id is int) return _fetchCommentCount(id);
        return 0;

      case 'postComment':
        final args = call.arguments;
        if (args is Map) {
          final id = args['id'];
          final comment = args['comment'];
          final parentId =
              args['parentCommentId'] is int ? args['parentCommentId'] as int : null;
          if (id is int && comment is String && comment.isNotEmpty) {
            try {
              await apiClient.postIllustComment(
                id,
                comment,
                parent_comment_id: parentId,
              );
              return true;
            } catch (_) {
              return false;
            }
          }
        }
        return false;

      case 'submitReport':
        return true;

      case 'fetchUserProfile':
        final args = call.arguments;
        if (args is Map) {
          final id = args['id'];
          final workType =
              args['workType'] is String ? args['workType'] as String : 'illust';
          final restrict =
              args['restrict'] is String ? args['restrict'] as String : 'public';
          final includeBookmarks = args['includeBookmarks'] == true;
          if (id is int) {
            return _fetchUserProfile(
              id,
              workType: workType,
              restrict: restrict,
              includeBookmarks: includeBookmarks,
            );
          }
        }
        return null;

      case 'fetchUserBookmarks':
        final args = call.arguments;
        if (args is Map) {
          final id = args['id'];
          final restrict =
              args['restrict'] is String ? args['restrict'] as String : 'public';
          if (id is int) {
            return _fetchUserBookmarks(id, restrict: restrict);
          }
        }
        return const <Map<String, Object?>>[];

      case 'fetchDetail':
        final id = call.arguments;
        if (id is int) return _fetchDetail(id);
        return null;

      case 'fetchRelated':
        final args = call.arguments;
        if (args is int) {
          return _fetchRelated(id: args);
        } else if (args is Map) {
          final id = int.tryParse('${args['id']}') ?? 0;
          final nextUrl =
              args['nextUrl'] is String ? args['nextUrl'] as String : null;
          final force = args['force'] == true;
          final isAI = args['isAI'] == true;
          return _fetchRelated(
            id: id,
            nextUrl: nextUrl,
            force: force,
            isAI: isAI,
          );
        }
        return const <String, Object?>{
          'items': <Map<String, Object?>>[],
          'nextUrl': null,
        };

      case 'fetchSpotlightArticle':
        final args = call.arguments;
        if (args is Map) {
          final url = args['url'] is String ? args['url'] as String : '';
          if (url.isNotEmpty) {
            return _fetchSpotlightArticle(url);
          }
        }
        return null;

      case 'fetchSpotlightList':
        final offsetUrl = call.arguments is String ? call.arguments as String : null;
        return _fetchSpotlightList(nextUrl: offsetUrl);

      case 'fetchHistory':
        final word = call.arguments is String ? (call.arguments as String).trim() : '';
        return _fetchHistory(word: word);

      case 'searchSauceNao':
        final path = call.arguments is String ? call.arguments as String : '';
        if (path.isNotEmpty) {
          return _searchSauceNao(path);
        }
        return const <String, Object?>{
          'error': 'Invalid image path',
          'results': <Map<String, Object?>>[],
        };

      case 'deleteHistoryItem':
        final id = call.arguments;
        if (id is int) {
          final provider = IllustPersistProvider();
          await provider.open();
          await provider.delete(id);
          return true;
        }
        return false;

      case 'clearHistory':
        final provider = IllustPersistProvider();
        await provider.open();
        await provider.deleteAll();
        return true;

      case 'bookmark':
        final args = call.arguments;
        if (args is Map) {
          final id = args['id'];
          final isPrivate = args['private'] == true;
          if (id is int) {
            final cached = NativeFeedBridge.cachedIllust(id);
            final store = IllustStore(id, cached);
            await store.star(restrict: isPrivate ? 'private' : 'public');
          }
        }
        return null;

      case 'save':
        final args = call.arguments;
        if (args is Map) {
          final id = args['id'];
          final page = args['page'] is int ? args['page'] as int : 0;
          if (id is int) {
            final illust = await _resolveIllust(id);
            if (illust != null) {
              saveStore.saveImage(illust, index: page);
            }
          }
        }
        return null;

      case 'saveAll':
        final id = call.arguments;
        if (id is int) {
          final illust = await _resolveIllust(id);
          if (illust != null) {
            saveStore.saveImage(illust);
          }
        }
        return null;

      case 'followAuthor':
        final args = call.arguments;
        if (args is Map) {
          final authorId = args['id'];
          final follow = args['follow'] == true;
          final isPrivate = args['private'] == true;
          if (authorId is int) {
            try {
              if (follow) {
                await apiClient.postFollowUser(
                  authorId,
                  isPrivate ? 'private' : 'public',
                );
              } else {
                await apiClient.postUnFollowUser(authorId);
              }
            } catch (_) {}
          }
        }
        return null;

      case 'openAuthor':
        final authorId = call.arguments;
        if (authorId is int) {
          await _rootShellChannel.invokeMethod<void>('openUserProfile', authorId);
        }
        return null;

      case 'openComments':
        final id = call.arguments;
        final ctx = _activeContext;
        if (id is int && ctx != null && ctx.mounted) {
          showArtworkComments(ctx, id);
        }
        return null;

      case 'openTag':
        final tag = call.arguments;
        if (tag is String && tag.isNotEmpty) {
          await openSearchResult(word: tag);
        }
        return null;

      case 'muteTag':
        final args = call.arguments;
        if (args is String && args.isNotEmpty) {
          await muteStore.insertBanTag(BanTagPersist(name: args, translateName: args));
        } else if (args is Map) {
          final name = args['name']?.toString() ?? '';
          final translated = args['translatedName']?.toString() ?? name;
          if (name.isNotEmpty) {
            await muteStore.insertBanTag(BanTagPersist(name: name, translateName: translated));
          }
        }
        return true;

      case 'searchFilterInit':
        return _searchFilterInit();

      case 'searchIllusts':
        if (call.arguments is Map) {
          return _searchIllusts(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return null;

      case 'searchUsers':
        if (call.arguments is Map) {
          return _searchUsers(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return null;

      case 'fetchQuickView':
        if (call.arguments is Map) {
          return _fetchQuickView(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return null;

      case 'fetchQuickViewBookmarkTags':
        if (call.arguments is Map) {
          final restrict = call.arguments['restrict']?.toString() ?? 'public';
          return _fetchQuickViewBookmarkTags(restrict: restrict);
        }
        return const {'tags': <Map<String, Object?>>[]};

      case 'fetchSeriesIllusts':
        if (call.arguments is Map) {
          return _fetchSeriesIllusts(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return null;

      case 'toggleWatchlist':
        if (call.arguments is Map) {
          final seriesId = int.tryParse('${call.arguments['seriesId']}') ?? 0;
          final add = call.arguments['add'] == true;
          if (seriesId > 0) {
            try {
              if (add) {
                await apiClient.watchListMangaAdd(seriesId);
              } else {
                await apiClient.watchListMangaDelete(seriesId);
              }
              return true;
            } catch (_) {
              return false;
            }
          }
        }
        return false;

      case 'authGetOOBEState':
        return {
          'languageNum': userSetting.languageNum,
          'networkMode': userSetting.networkMode.code,
          'oauthNetworkMode': userSetting.oauthNetworkMode.code,
          'guideCompleted': Prefer.getBool('guide_enable') == false,
          'loggedIn': accountStore.now != null,
        };

      case 'authSetLanguage':
        final idx = call.arguments is int
            ? call.arguments as int
            : (call.arguments is Map ? call.arguments['index'] as int? : null);
        if (idx != null) {
          await userSetting.setLanguageNum(idx);
          return true;
        }
        return false;

      case 'authSetNetworkMode':
        final code = call.arguments is String
            ? call.arguments as String
            : (call.arguments is Map ? call.arguments['mode']?.toString() : null);
        if (code != null) {
          final mode = NetworkMode.fromCode(code);
          await userSetting.setNetworkMode(mode);
          return true;
        }
        return false;

      case 'authCompleteOOBE':
        await userSetting.setLanguageNum(userSetting.languageNum);
        await Prefer.setBool('guide_enable', false);
        return true;

      case 'fetchDownloadJobs':
        final args = call.arguments is Map
            ? Map<Object?, Object?>.from(call.arguments as Map)
            : const <Object?, Object?>{};
        return _fetchDownloadJobs(
          status: args['status'] is int ? args['status'] as int : 10,
          asc: args['asc'] == true,
        );

      case 'retryDownloadJob':
        if (call.arguments is Map) {
          final id = call.arguments['id'] is int ? call.arguments['id'] as int : null;
          final url = call.arguments['url']?.toString();
          await _retryDownloadJob(id: id, url: url);
          return true;
        }
        return false;

      case 'retryFailedDownloadJobs':
        await _retryFailedDownloadJobs();
        return true;

      case 'deleteDownloadJob':
        if (call.arguments is Map && call.arguments['id'] is int) {
          final provider = TaskPersistProvider();
          await provider.open();
          await provider.remove(call.arguments['id'] as int);
          return true;
        }
        return false;

      case 'clearDownloadJobs':
        final onlyCompleted =
            call.arguments is Map && call.arguments['onlyCompleted'] == true;
        await _clearDownloadJobs(onlyCompleted: onlyCompleted);
        return true;

      case 'fetchBoardNotices':
        final refresh = call.arguments is Map && call.arguments['refresh'] == true;
        return _fetchBoardNotices(refresh: refresh);

      case 'fetchRecommendedManga':
        final nextUrl = call.arguments is Map && call.arguments['nextUrl'] is String
            ? call.arguments['nextUrl'] as String
            : null;
        return _fetchRecommendedManga(nextUrl: nextUrl);

      case 'authGenerateLoginUrl':
        final create = call.arguments is Map && call.arguments['create'] == true;
        try {
          final url = await OAuthClient.generateWebviewUrl(create: create);
          return {
            'url': url,
            'usesCompatibleConnection':
                userSetting.oauthNetworkMode.usesCompatibleConnection,
          };
        } catch (e) {
          return {'error': e.toString()};
        }

      case 'authCompleteOAuth':
        final rawUrl = call.arguments is String
            ? call.arguments as String
            : (call.arguments is Map ? call.arguments['url']?.toString() : null);
        if (rawUrl != null && rawUrl.isNotEmpty) {
          return _completeNativeOAuth(rawUrl);
        }
        return {'ok': false, 'error': 'Invalid callback URL'};

      case 'authLoginWithToken':
        final token = call.arguments is String
            ? call.arguments as String
            : (call.arguments is Map ? call.arguments['token']?.toString() : null);
        if (token != null && token.trim().isNotEmpty) {
          return _loginWithRefreshToken(token.trim());
        }
        return {'ok': false, 'error': 'Empty token'};

      case 'authAccountState':
        final now = accountStore.now;
        return {
          'loggedIn': now != null,
          if (now != null) 'userId': now.userId,
          if (now != null) 'name': now.name,
          if (now != null) 'account': now.account,
          if (now != null) 'isPremium': now.isPremium == 1,
        };

      case 'muteWork':
        final id = call.arguments;
        if (id is int) {
          final illust = await _resolveIllust(id);
          await muteStore.insertBanIllusts(
            BanIllustIdPersist(illustId: id.toString(), name: illust?.title ?? ''),
          );
        }
        return null;

      case 'muteAuthor':
        final authorId = call.arguments;
        if (authorId is int) {
          await muteStore.insertBanUserId(authorId.toString(), '');
        }
        return null;

      case 'report':
        final id = call.arguments;
        final ctx = _activeContext;
        if (id is int && ctx != null && ctx.mounted) {
          await Reporter.show(
            ctx,
            Uri.https('www.pixiv.net', '/artworks/$id'),
          );
        }
        return null;
    }
    return null;
  }

  static Future<Illusts?> _resolveIllust(int id) async {
    final cached = NativeFeedBridge.cachedIllust(id);
    if (cached != null) return cached;
    try {
      final response = await apiClient.getIllustDetail(id);
      final parsed = Illusts.fromJson(response.data['illust']);
      NativeFeedBridge.cacheIllust(parsed);
      return parsed;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, Object?>?> _fetchUserProfile(
    int id, {
    required String workType,
    required String restrict,
    required bool includeBookmarks,
  }) async {
    try {
      // Run user metadata + works in parallel instead of sequentially so
      // Artist Profile opens in less than half the time; lazy-load bookmarks
      // only when the user actually switches to the Bookmarks tab!
      Future<dynamic> safeCall(Future<dynamic> Function() fn) async {
        try {
          return await fn();
        } catch (_) {
          return null;
        }
      }

      final futures = <Future<dynamic>>[
        apiClient.getUser(id),
        safeCall(() => apiClient.getUserIllusts(id, workType)),
        if (includeBookmarks)
          safeCall(() => apiClient.getBookmarksIllust(id, restrict, null)),
      ];
      final results = await Future.wait(futures);
      final userResp = results[0];
      final detail = UserDetail.fromJson(userResp.data);

      List<Illusts> works = [];
      if (results[1] != null) {
        try {
          works = Recommend.fromJson(results[1].data).illusts;
        } catch (_) {}
      }

      List<Illusts>? bookmarks;
      if (includeBookmarks && results.length > 2 && results[2] != null) {
        try {
          bookmarks = Recommend.fromJson(results[2].data).illusts;
        } catch (_) {
          bookmarks = const [];
        }
      }

      final avatarUrl = detail.user.profileImageUrls.medium;
      final bannerUrl = detail.profile.background_image_url ??
          (works.isNotEmpty ? works.first.cardPreviewUrl : '');
      final isMe = accountStore.now?.userId == id.toString();
      final isPad = _activeContext != null &&
          MediaQuery.sizeOf(_activeContext!).shortestSide >= 600;
      final cols = isPad ? userSetting.hCrossCount : userSetting.crossCount;

      return {
        'id': detail.user.id,
        'name': detail.user.name,
        'account': detail.user.account,
        'avatarPath': _localDemoAsset(avatarUrl),
        'avatarUrl': avatarUrl,
        'bannerPath': _localDemoAsset(bannerUrl),
        'bannerUrl': bannerUrl.isEmpty ? null : bannerUrl,
        'isFollowed': detail.user.isFollowed ?? false,
        'isMe': isMe,
        'comment': detail.user.comment ?? '',
        'totalFollowUsers': detail.profile.total_follow_users,
        'totalIllusts': detail.profile.total_illusts,
        'totalManga': detail.profile.total_manga,
        'webpage': detail.profile.webpage,
        'twitterUrl': detail.profile.twitter_url,
        'region': detail.profile.region,
        'config': NativeFeedBridge.displayConfig(columns: cols),
        'works': [for (final w in works) NativeFeedBridge.serializeArtwork(w)],
        if (bookmarks != null)
          'bookmarks': [
            for (final b in bookmarks) NativeFeedBridge.serializeArtwork(b),
          ],
      };
    } catch (_) {
      return null;
    }
  }

  static Future<List<Map<String, Object?>>> _fetchUserBookmarks(
    int id, {
    required String restrict,
  }) async {
    try {
      final resp = await apiClient.getBookmarksIllust(id, restrict, null);
      final list = Recommend.fromJson(resp.data).illusts;
      return [for (final b in list) NativeFeedBridge.serializeArtwork(b)];
    } catch (_) {
      return const <Map<String, Object?>>[];
    }
  }

  static Future<int> _fetchCommentCount(int id) async {
    final cached = NativeFeedBridge.cachedIllust(id);
    if (cached?.totalComments != null) {
      return cached!.totalComments!;
    }
    try {
      final response = await apiClient.getIllustComments(id);
      final parsed = CommentResponse.fromJson(response.data);
      return parsed.totalComments ?? parsed.comments.length;
    } catch (_) {
      return 0;
    }
  }

  static Future<List<Map<String, Object?>>> _fetchComments(int id) async {
    try {
      final response = await apiClient.getIllustComments(id, force: true);
      final parsed = CommentResponse.fromJson(response.data);
      return [
        for (final c in parsed.comments)
          {
            'id': c.id ?? 0,
            'userName': c.user?.name ?? '',
            'userId': c.user?.id ?? 0,
            'avatarPath': _localDemoAsset(c.user?.profileImageUrls.medium ?? ''),
            'avatarUrl': c.user?.profileImageUrls.medium,
            'date': c.date == null
                ? ''
                : '${c.date!.year}-${c.date!.month.toString().padLeft(2, '0')}-${c.date!.day.toString().padLeft(2, '0')}',
            'comment': c.comment ?? '',
            'stampUrl': c.stamp?.stamp_url,
            'hasReplies': c.hasReplies ?? false,
          },
      ];
    } catch (_) {
      return const <Map<String, Object?>>[];
    }
  }

  static Future<Map<String, Object?>?> _fetchDetail(int id) async {
    try {
      Illusts? illust = NativeFeedBridge.cachedIllust(id);
      if (illust == null) {
        final response = await apiClient.getIllustDetail(id);
        illust = Illusts.fromJson(response.data['illust']);
        NativeFeedBridge.cacheIllust(illust);
      }

      // Record browsing history non-blockingly so SQLite history stays 100% live.
      unawaited(History.insertIllust(illust).catchError((_) {}));

      final isManga = illust.type == 'manga';
      final selectedQuality =
          isManga ? userSetting.mangaQuality : userSetting.pictureQuality;
      final pages = <Map<String, Object?>>[];
      if (illust.metaPages.isNotEmpty) {
        for (var i = 0; i < illust.metaPages.length; i++) {
          final page = illust.metaPages[i];
          final urls = page.imageUrls;
          final detailUrl = isManga
              ? illust.managaDetailImageUrl(i)
              : illust.illustDetailImageUrl(i);
          // Load strictly one tier lower than the user's selected quality first
          // (skip if the user already selected the lowest tier = 0 / medium).
          String? lowerTierUrl;
          if (selectedQuality >= 2) {
            lowerTierUrl = urls?.large ?? urls?.medium;
          } else if (selectedQuality == 1) {
            lowerTierUrl = urls?.medium;
          }
          if (lowerTierUrl == detailUrl) {
            lowerTierUrl = null;
          }
          final origUrl = urls?.original ?? detailUrl;
          pages.add({
            'lowPreviewPath':
                lowerTierUrl == null ? null : _localDemoAsset(lowerTierUrl),
            'lowPreviewUrl': lowerTierUrl,
            'previewPath': _localDemoAsset(detailUrl),
            'previewUrl': detailUrl,
            'originalPath': _localDemoAsset(origUrl),
            'originalUrl': origUrl,
            'width': illust.width,
            'height': illust.height,
          });
        }
      } else {
        final detailUrl =
            isManga ? illust.managaDetailUrl : illust.illustDetailUrl;
        String? lowerTierUrl;
        if (selectedQuality >= 2) {
          lowerTierUrl = illust.imageUrls.large;
        } else if (selectedQuality == 1) {
          lowerTierUrl = illust.imageUrls.medium;
        }
        if (lowerTierUrl == detailUrl) {
          lowerTierUrl = null;
        }
        final origUrl = illust.metaSinglePage?.originalImageUrl ?? detailUrl;
        pages.add({
          'lowPreviewPath':
              lowerTierUrl == null ? null : _localDemoAsset(lowerTierUrl),
          'lowPreviewUrl': lowerTierUrl,
          'previewPath': _localDemoAsset(detailUrl),
          'previewUrl': detailUrl,
          'originalPath': _localDemoAsset(origUrl),
          'originalUrl': origUrl,
          'width': illust.width,
          'height': illust.height,
        });
      }

      List<Map<String, Object?>>? ugoiraFrames;
      if (illust.type == 'ugoira' && DemoMode.active) {
        ugoiraFrames = [
          for (var i = 1; i <= 4; i++)
            {
              'path': 'assets/demo/landscape-$i.png',
              'url': null,
              'delayMs': 420,
            },
        ];
      }

      final avatarUrl = illust.user.profileImageUrls.medium;
      return {
        'id': illust.id,
        'title': illust.title,
        'caption': illust.caption,
        'authorId': illust.user.id,
        'authorName': illust.user.name,
        'authorAvatarPath': _localDemoAsset(avatarUrl),
        'authorAvatarUrl': avatarUrl,
        'isFollowed': illust.user.isFollowed ?? false,
        'isBookmarked': illust.isBookmarked,
        'totalBookmarks': illust.totalBookmarks,
        'totalView': illust.totalView,
        'totalComments': illust.totalComments,
        'createDate': illust.createDate.length >= 10
            ? illust.createDate.substring(0, 10)
            : illust.createDate,
        'width': illust.width,
        'height': illust.height,
        'isAI': illust.illustAIType == 2,
        'isUgoira': illust.type == 'ugoira',
        'isNsfw': illust.isNsfw,
        'nsfwMode': userSetting.nsfwDisplayMode.name,
        'zoomIsOriginal': userSetting.zoomQuality == 1,
        'pages': pages,
        'tags': [
          for (final tag in illust.tags)
            {
              'name': tag.name,
              'translatedName': tag.translatedName,
            },
        ],
        if (ugoiraFrames != null) 'ugoiraFrames': ugoiraFrames,
      };
    } catch (_) {
      return null;
    }
  }

  static ({List<Illusts> illusts, String? nextUrl}) _parseRelatedPayload(
    dynamic rawData,
  ) {
    final body = rawData is String ? jsonDecode(rawData) : rawData;
    if (body is! Map) {
      throw const FormatException('Invalid related response payload');
    }
    final map = Map<String, dynamic>.from(body);
    final rawNext = map['next_url'];
    final parsedNextUrl =
        rawNext is String && rawNext.isNotEmpty ? rawNext : null;
    final rawList = map['illusts'];
    final illusts = <Illusts>[];
    if (rawList is List) {
      for (final entry in rawList) {
        if (entry is! Map) continue;
        try {
          illusts.add(Illusts.fromJson(Map<String, dynamic>.from(entry)));
        } catch (_) {
          // Parse defensively item-by-item so one malformed illust never drops the page.
        }
      }
    }
    return (illusts: illusts, nextUrl: parsedNextUrl);
  }

  static Future<Map<String, Object?>> _fetchRelated({
    required int id,
    String? nextUrl,
    bool force = false,
    bool isAI = false,
  }) async {
    if (id <= 0 && (nextUrl == null || nextUrl.isEmpty)) {
      return const <String, Object?>{
        'items': <Map<String, Object?>>[],
        'nextUrl': null,
      };
    }

    Future<({List<Illusts> illusts, String? nextUrl})> requestPage({
      String? pageUrl,
      required bool forceRefresh,
    }) async {
      final relatedResp = (pageUrl != null && pageUrl.isNotEmpty)
          ? await apiClient.getNext(pageUrl)
          : await apiClient.getIllustRelated(id, force: forceRefresh);
      return _parseRelatedPayload(relatedResp.data);
    }

    try {
      final isFirstPage = nextUrl == null || nextUrl.isEmpty;
      ({List<Illusts> illusts, String? nextUrl}) parsed;
      try {
        parsed = await requestPage(pageUrl: nextUrl, forceRefresh: force);
        if (isFirstPage && !force && parsed.illusts.isEmpty) {
          // Stale or empty cache entry: bypass cache once with CachePolicy.noCache.
          parsed = await requestPage(pageUrl: null, forceRefresh: true);
        }
      } catch (_) {
        // Retry once bypassing Dio cache if the cached/initial call threw.
        parsed = await requestPage(pageUrl: nextUrl, forceRefresh: true);
      }

      var currentIsAI =
          isAI || (id > 0 && NativeFeedBridge.cachedIllust(id)?.illustAIType == 2);
      if (!currentIsAI &&
          id > 0 &&
          NativeFeedBridge.cachedIllust(id) == null &&
          muteStore.banAIIllust &&
          parsed.illusts.any((e) => e.illustAIType == 2)) {
        final source = await _resolveIllust(id);
        if (source?.illustAIType == 2) {
          currentIsAI = true;
        }
      }

      List<Map<String, Object?>> filterPage(List<Illusts> items) =>
          <Map<String, Object?>>[
            for (final rel in items)
              if (!rel.hateByUser(ai: currentIsAI))
                NativeFeedBridge.serializeArtwork(rel),
          ];

      var filtered = filterPage(parsed.illusts);
      var currentNextUrl = parsed.nextUrl;
      var extraPagesFollowed = 0;

      // If client-side filtering (e.g. muted tags/users/AI) dropped all items on this
      // page while Pixiv still has a next_url, follow up to 2 additional pages so
      // related recommendations aren't prematurely empty.
      while (filtered.isEmpty &&
          currentNextUrl != null &&
          currentNextUrl.isNotEmpty &&
          extraPagesFollowed < 2) {
        extraPagesFollowed++;
        try {
          final nextParsed = await requestPage(
            pageUrl: currentNextUrl,
            forceRefresh: true,
          );
          currentNextUrl = nextParsed.nextUrl;
          if (nextParsed.illusts.isEmpty) break;
          filtered = filterPage(nextParsed.illusts);
        } catch (_) {
          break;
        }
      }

      return {
        'nextUrl': currentNextUrl,
        'items': filtered,
      };
    } catch (_) {
      return const <String, Object?>{
        'items': <Map<String, Object?>>[],
        'nextUrl': null,
      };
    }
  }

  static Map<String, Object?> _serializeInterviewBlock(InterviewBlock block) {
    final imgUrl = block.imageUrl ?? '';
    final avatarUrl = block.avatarUrl ?? '';
    final imgPath = imgUrl.isEmpty ? null : _localDemoAsset(imgUrl);
    final avatarPath = avatarUrl.isEmpty ? null : _localDemoAsset(avatarUrl);
    final cachedIllust = (block.illustId != null && block.illustId! > 0)
        ? NativeFeedBridge.cachedIllust(block.illustId!)
        : null;
    return {
      'type': block.type,
      if (block.text != null && block.text!.isNotEmpty) 'text': block.text,
      if (block.title != null && block.title!.isNotEmpty) 'title': block.title,
      if (block.caption != null && block.caption!.isNotEmpty)
        'caption': block.caption,
      if (imgPath != null) 'imagePath': imgPath,
      if (imgPath == null && imgUrl.isNotEmpty) 'imageUrl': imgUrl,
      if (avatarPath != null) 'avatarPath': avatarPath,
      if (avatarPath == null && avatarUrl.isNotEmpty) 'avatarUrl': avatarUrl,
      if (block.speakerName != null && block.speakerName!.isNotEmpty)
        'speakerName': block.speakerName,
      if (block.bio != null && block.bio!.isNotEmpty) 'bio': block.bio,
      if (block.userId != null && block.userId! > 0) 'userId': block.userId,
      if (block.links.isNotEmpty)
        'links': [for (final link in block.links) link.toMap()],
      if (block.illustId != null && block.illustId! > 0)
        'illustId': block.illustId,
      if (block.authorName != null && block.authorName!.isNotEmpty)
        'authorName': block.authorName,
      if (block.authorId != null && block.authorId! > 0)
        'authorId': block.authorId,
      if (cachedIllust != null) 'width': cachedIllust.width,
      if (cachedIllust != null) 'height': cachedIllust.height,
      if (block.articleId != null && block.articleId! > 0)
        'articleId': block.articleId,
      if (block.articleUrl != null && block.articleUrl!.isNotEmpty)
        'articleUrl': block.articleUrl,
      if (block.publishDate != null && block.publishDate!.isNotEmpty)
        'publishDate': block.publishDate,
      if (block.category != null && block.category!.isNotEmpty)
        'category': block.category,
      if (block.subcategoryLabel != null && block.subcategoryLabel!.isNotEmpty)
        'subcategoryLabel': block.subcategoryLabel,
      if (block.tags.isNotEmpty) 'tags': block.tags,
      if (block.videoUrl != null && block.videoUrl!.isNotEmpty)
        'videoUrl': block.videoUrl,
    };
  }

  static Future<Map<String, Object?>?> _fetchSpotlightArticle(String url) async {
    try {
      final store = SoupStore();
      await store.fetch(url);
      final works = <Map<String, Object?>>[];
      for (final am in store.amWorks) {
        final link = am.arworkLink ?? '';
        final userLink = am.userLink ?? '';
        final artId = int.tryParse(
              Uri.tryParse(link)?.pathSegments.lastWhere(
                        (s) => s.isNotEmpty,
                        orElse: () => '',
                      ) ??
                  '',
            ) ??
            0;
        final userId = int.tryParse(
              Uri.tryParse(userLink)?.pathSegments.lastWhere(
                        (s) => s.isNotEmpty,
                        orElse: () => '',
                      ) ??
                  '',
            ) ??
            0;
        if (artId <= 0) continue;
        final cached = NativeFeedBridge.cachedIllust(artId);
        final imgUrl = am.showImage ?? '';
        final avatarUrl = am.userImage ?? '';
        works.add({
          'id': artId,
          'title': am.title ?? '',
          'authorName': am.user ?? '',
          'authorId': userId,
          'width': cached?.width ?? 1000,
          'height': cached?.height ?? (artId % 3 == 0 ? 1280 : (artId % 2 == 0 ? 820 : 1080)),
          'imagePath': _localDemoAsset(imgUrl),
          'imageUrl': imgUrl,
          'avatarPath': _localDemoAsset(avatarUrl),
          'avatarUrl': avatarUrl,
        });
      }
      final collectionArticles = <Map<String, Object?>>[
        for (final entry in store.collectionArticles)
          {
            'id': entry.id,
            'title': entry.title,
            'articleUrl': entry.articleUrl,
            if (entry.publishDate != null && entry.publishDate!.isNotEmpty)
              'publishDate': entry.publishDate,
            if (entry.category != null && entry.category!.isNotEmpty)
              'category': entry.category,
            if (entry.subcategoryLabel != null &&
                entry.subcategoryLabel!.isNotEmpty)
              'subcategoryLabel': entry.subcategoryLabel,
            if (_localDemoAsset(entry.thumbnail) != null)
              'thumbnailPath': _localDemoAsset(entry.thumbnail),
            if (_localDemoAsset(entry.thumbnail) == null &&
                entry.thumbnail.isNotEmpty)
              'thumbnailUrl': entry.thumbnail,
            if (entry.sectionHeading != null &&
                entry.sectionHeading!.isNotEmpty)
              'sectionHeading': entry.sectionHeading,
            if (entry.tags.isNotEmpty) 'tags': entry.tags,
          },
      ];
      final interviewBlocks = <Map<String, Object?>>[
        for (final block in store.interviewBlocks)
          _serializeInterviewBlock(block),
      ];
      final hydratedCoverPath = store.articleCoverUrl == null
          ? null
          : _localDemoAsset(store.articleCoverUrl!);
      return {
        if (store.articleTitle != null && store.articleTitle!.isNotEmpty)
          'title': store.articleTitle,
        if (store.articlePublishDate != null &&
            store.articlePublishDate!.isNotEmpty)
          'publishDate': store.articlePublishDate,
        if (store.articleCategory != null && store.articleCategory!.isNotEmpty)
          'category': store.articleCategory,
        if (hydratedCoverPath != null) 'coverPath': hydratedCoverPath,
        if (hydratedCoverPath == null &&
            store.articleCoverUrl != null &&
            store.articleCoverUrl!.isNotEmpty)
          'coverUrl': store.articleCoverUrl,
        'description': (store.description ?? '').trim(),
        'tags': store.articleTags,
        'loadFailed': store.loadFailed,
        'nsfwMode': userSetting.nsfwDisplayMode.name,
        'isInterview': store.isInterview,
        'interviewBlocks': interviewBlocks,
        'works': works,
        'collectionArticles': collectionArticles,
      };
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, Object?>?> _fetchSpotlightList({String? nextUrl}) async {
    try {
      final resp = nextUrl == null || nextUrl.isEmpty
          ? await apiClient.getSpotlightArticles('all')
          : await apiClient.getNext(nextUrl);
      final parsed = SpotlightResponse.fromJson(resp.data);
      return {
        'nextUrl': parsed.nextUrl,
        'articles': [
          for (final a in parsed.spotlightArticles)
            NativeFeedBridge.serializeSpotlight(a),
        ],
      };
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, Object?>> _fetchHistory({required String word}) async {
    final provider = IllustPersistProvider();
    await provider.open();
    final raw = word.isEmpty
        ? await provider.getAllAccount()
        : await provider.getLikeIllusts(word);
    final reversed = raw.reversed.toList();
    final isPad = _activeContext != null &&
        MediaQuery.sizeOf(_activeContext!).shortestSide >= 600;
    final cols = isPad ? 4 : 2;
    return {
      'config': NativeFeedBridge.displayConfig(columns: cols),
      'items': [
        for (final entry in reversed)
          {
            'id': entry.illustId,
            'title': entry.title ?? '',
            'authorName': entry.userName ?? '',
            'authorId': entry.userId,
            'imagePath': _localDemoAsset(entry.pictureUrl),
            'imageUrl': entry.pictureUrl,
            'visitedAtMs': entry.time,
          },
      ],
    };
  }

  static Future<Map<String, Object?>> _searchSauceNao(String path) async {
    if (DemoMode.active) {
      await Future<void>.delayed(const Duration(milliseconds: 380));
      final catalog = DemoCatalog.instance;
      const demoMatches = [
        (1, '96.4%'),
        (4, '91.8%'),
        (6, '88.2%'),
        (12, '83.5%'),
      ];
      final results = <Map<String, Object?>>[];
      for (final (artId, sim) in demoMatches) {
        final illust = Illusts.fromJson(catalog.work(artId));
        final card = NativeFeedBridge.serializeArtwork(illust);
        results.add({
          'similarity': sim,
          'card': card,
        });
      }
      return {'results': results};
    }

    try {
      Uint8List? bytes;
      try {
        bytes = await const MethodChannel(
          'pixez/sauceNaoImage',
        ).invokeMethod<Uint8List>('prepare', path);
      } catch (_) {}
      bytes ??= await File(path).readAsBytes();
      if (bytes.isEmpty) {
        return {'error': '无法读取所选图片文件', 'results': const <Map<String, Object?>>[]};
      }

      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://saucenao.com',
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 25),
        ),
      );
      final formData = FormData.fromMap({
        'file': MultipartFile.fromBytes(
          bytes,
          filename: 'image.jpg',
          contentType: DioMediaType('image', 'jpeg'),
        ),
      });
      final response = await dio.post<dynamic>('/search.php', data: formData);
      final rawMatches = _parseSauceNaoRaw(response.data);
      if (rawMatches.isEmpty) {
        return {'results': const <Map<String, Object?>>[]};
      }

      // Enrich top matches in parallel with `apiClient.getIllustDetail` so
      // thumbnails use Pixiv's authenticated cache/mirror host and opening any
      // match flies straight into `ArtworkPagerViewController` in 0ms!
      final enriched = await Future.wait(
        rawMatches.take(12).map((m) async {
          final illust = await _resolveIllust(m.illustId);
          if (illust != null) {
            return <String, Object?>{
              'similarity': m.similarity,
              'card': NativeFeedBridge.serializeArtwork(illust),
            };
          }
          return <String, Object?>{
            'similarity': m.similarity,
            'card': {
              'id': m.illustId,
              'title': m.title ?? 'Pixiv #${m.illustId}',
              'authorName': m.author ?? '',
              'authorId': m.authorId ?? 0,
              if (m.thumbnail != null && m.thumbnail!.isNotEmpty)
                'imageUrl': m.thumbnail,
              'width': 1000,
              'height': 1000,
              'pageCount': 1,
              'isBookmarked': false,
              'isAI': false,
              'isUgoira': false,
              'isMuted': false,
              'isNsfw': false,
              'tags': const <String>[],
            },
          };
        }),
      );
      return {'results': enriched};
    } on DioException catch (e) {
      return {
        'error': e.message ?? 'SauceNAO 网络请求失败，请稍后重试',
        'results': const <Map<String, Object?>>[],
      };
    } catch (e) {
      return {
        'error': e.toString(),
        'results': const <Map<String, Object?>>[],
      };
    }
  }

  static List<({int illustId, String? similarity, String? title, String? author, int? authorId, String? thumbnail})>
      _parseSauceNaoRaw(dynamic raw) {
    final results = <({int illustId, String? similarity, String? title, String? author, int? authorId, String? thumbnail})>[];
    final seen = <int>{};

    int? extractPixivIdFromUrl(String link) {
      if (!link.contains('pixiv.net')) return null;
      final uri = Uri.tryParse(link);
      if (uri == null) return null;
      final fromQuery = uri.queryParameters['illust_id'];
      if (fromQuery != null) return int.tryParse(fromQuery);
      final match = RegExp(r'artworks/(\d+)').firstMatch(link);
      if (match != null) return int.tryParse(match.group(1)!);
      return null;
    }

    int? extractUserIdFromUrl(String link) {
      if (!link.contains('pixiv.net')) return null;
      final uri = Uri.tryParse(link);
      final q = uri?.queryParameters['id'];
      if (q != null) return int.tryParse(q);
      final m = RegExp(r'users/(\d+)').firstMatch(link);
      if (m != null) return int.tryParse(m.group(1)!);
      return null;
    }

    try {
      final decoded = raw is String ? jsonDecode(raw) : (raw is Map ? raw : null);
      if (decoded is Map && decoded['results'] is List) {
        for (final item in decoded['results'] as List) {
          if (item is! Map) continue;
          final header = item['header'];
          final data = item['data'];
          if (data is! Map) continue;
          int? illustId;
          final pixivId = data['pixiv_id'];
          if (pixivId is int) {
            illustId = pixivId;
          } else if (pixivId is String) {
            illustId = int.tryParse(pixivId);
          } else if (data['ext_urls'] is List) {
            for (final u in data['ext_urls'] as List) {
              illustId = extractPixivIdFromUrl(u?.toString() ?? '');
              if (illustId != null) break;
            }
          }
          if (illustId == null || !seen.add(illustId)) continue;
          final simRaw = header is Map ? header['similarity']?.toString() : null;
          final sim = simRaw == null
              ? null
              : (simRaw.contains('%') ? simRaw : '$simRaw%');
          results.add((
            illustId: illustId,
            similarity: sim,
            title: data['title']?.toString(),
            author: (data['member_name'] ?? data['author_name'] ?? data['author'])?.toString(),
            authorId: int.tryParse('${data['member_id'] ?? ''}'),
            thumbnail: header is Map ? header['thumbnail']?.toString() : null,
          ));
        }
        if (results.isNotEmpty) return results;
      }
    } catch (_) {}

    if (raw is String) {
      final document = html_parser.parse(raw);
      final nodes = document.querySelectorAll('.result');
      for (final node in nodes) {
        int? illustId;
        int? authorId;
        String? author;
        for (final anchor in node.querySelectorAll('a')) {
          final link = anchor.attributes['href'] ?? '';
          if (illustId == null) {
            illustId = extractPixivIdFromUrl(link);
          }
          if (authorId == null && (link.contains('member.php') || link.contains('/users/'))) {
            authorId = extractUserIdFromUrl(link);
            author = anchor.text.trim();
          }
        }
        if (illustId == null || !seen.add(illustId)) continue;
        final thumb = node.querySelector('.resultimage img')?.attributes['src'] ??
            node.querySelector('img')?.attributes['src'];
        final sim = node.querySelector('.resultsimilarityinfo')?.text.trim();
        final title = node.querySelector('.resulttitle')?.text.trim();
        results.add((
          illustId: illustId,
          similarity: sim,
          title: title,
          author: author,
          authorId: authorId,
          thumbnail: thumb,
        ));
      }
      if (results.isNotEmpty) return results;

      for (final anchor in document.querySelectorAll('a')) {
        final link = anchor.attributes['href'] ?? '';
        final illustId = extractPixivIdFromUrl(link);
        if (illustId == null || !seen.add(illustId)) continue;
        final imgEl = anchor.querySelector('img') ?? anchor.parent?.querySelector('img');
        results.add((
          illustId: illustId,
          similarity: null,
          title: null,
          author: null,
          authorId: null,
          thumbnail: imgEl?.attributes['src'],
        ));
      }
    }
    return results;
  }

  static final _demoImagePattern = RegExp(r'^http://127\.0\.0\.1:\d+/demo/(\d{1,2})\.png$');

  static String? _localDemoAsset(String url) {
    if (url.isEmpty) return null;
    if (url.startsWith('assets/')) return url;
    final match = _demoImagePattern.firstMatch(url);
    if (match != null) {
      return 'assets/demo/landscape-${match.group(1)}.png';
    }
    final landscape = RegExp(r'landscape-(\d+)').firstMatch(url);
    if (landscape != null) {
      return 'assets/demo/landscape-${landscape.group(1)}.png';
    }
    return null;
  }

  // MARK: - P1 Native Search / QuickView / Auth RPCs

  static const _searchFilterPrefix = 'illust_search_result_';
  static const _searchRememberKey =
      'illust_search_result_record_remember_current_selection';
  static final Map<String, EstimatedPopularity> _estimatedSessions = {};

  static Map<String, Object?> _currentFeedConfig() {
    final ctx = _activeContext;
    final media = ctx != null ? MediaQuery.maybeOf(ctx) : null;
    final isPad = (media?.size.shortestSide ?? 390) >= 600;
    final cols = isPad ? userSetting.hCrossCount : userSetting.crossCount;
    return NativeFeedBridge.displayConfig(columns: cols);
  }

  static bool _isIllustMuted(Illusts illust) {
    if (illust.isMuted) return true;
    for (final b in muteStore.banillusts) {
      if (b.illustId == illust.id.toString()) return true;
    }
    for (final b in muteStore.banUserIds) {
      if (b.userId == illust.user.id.toString()) return true;
    }
    for (final tag in illust.tags) {
      for (final b in muteStore.banTags) {
        if (b.name == tag.name) return true;
      }
    }
    return false;
  }

  static Map<String, Object?> _serializeUserPreview(UserPreviews preview) {
    final avatarUrl = preview.user.profileImageUrls.medium;
    final avatarLocal = NativeFeedBridge.localPathForUrl(avatarUrl);
    return {
      'id': preview.user.id,
      'name': preview.user.name,
      'account': preview.user.account,
      if (avatarLocal != null) 'avatarPath': avatarLocal,
      if (avatarLocal == null && avatarUrl.isNotEmpty) 'avatarUrl': avatarUrl,
      'isFollowed': preview.user.isFollowed ?? false,
      'illusts': [
        for (final illust in preview.illusts.take(3))
          NativeFeedBridge.serializeArtwork(illust),
      ],
    };
  }

  static Map<String, Object?> _searchFilterInit() {
    final remember = Prefer.getBool(_searchRememberKey) ?? false;
    return {
      'isPremium': accountStore.now?.isPremium == 1,
      'rememberSelection': remember,
      'sort': remember
          ? (Prefer.getString('${_searchFilterPrefix}_search_sort') ?? 'date_desc')
          : 'date_desc',
      'searchTarget': remember
          ? (Prefer.getString('${_searchFilterPrefix}_search_target') ??
              'partial_match_for_tags')
          : 'partial_match_for_tags',
      'ugoiraFilter': remember
          ? (Prefer.getInt('${_searchFilterPrefix}_ugoira_filter') ?? 0)
          : 0,
      'searchAIType': remember
          ? (Prefer.getInt('${_searchFilterPrefix}_search_ai_type') ?? 0)
          : 0,
    };
  }

  static Future<Map<String, Object?>> _searchIllusts(
    Map<Object?, Object?> args,
  ) async {
    final rawWord = args['word']?.toString().trim() ?? '';
    if (rawWord.isEmpty) {
      return {
        'artworks': const <Map<String, Object?>>[],
        'config': _currentFeedConfig(),
        'isPremium': accountStore.now?.isPremium == 1,
      };
    }

    final sort = args['sort']?.toString() ?? 'date_desc';
    final searchTarget =
        args['searchTarget']?.toString() ?? 'partial_match_for_tags';
    final ugoiraFilter = args['ugoiraFilter'] is int
        ? args['ugoiraFilter'] as int
        : 0;
    final starValue = args['starValue'] is int ? args['starValue'] as int : 0;
    final searchAIType = args['searchAIType'] is int
        ? args['searchAIType'] as int
        : 0;
    final popularPreview = args['popularPreview'] == true;
    final force = args['force'] == true;
    final nextUrl = args['nextUrl'] is String && (args['nextUrl'] as String).isNotEmpty
        ? args['nextUrl'] as String
        : null;
    final sessionKey = args['sessionKey']?.toString() ?? rawWord;

    if (args['persistPreferences'] == true) {
      final remember = args['rememberSelection'] == true;
      await Prefer.setBool(_searchRememberKey, remember);
      if (remember) {
        await Prefer.setString('${_searchFilterPrefix}_search_target', searchTarget);
        await Prefer.setString('${_searchFilterPrefix}_search_sort', sort);
        await Prefer.setInt('${_searchFilterPrefix}_search_ai_type', searchAIType);
        await Prefer.setInt('${_searchFilterPrefix}_ugoira_filter', ugoiraFilter);
      }
    }

    DateTime? startDate;
    DateTime? endDate;
    final startMs = args['startDateMs'];
    final endMs = args['endDateMs'];
    if (startMs is int && endMs is int) {
      final s = DateTime.fromMillisecondsSinceEpoch(startMs);
      final e = DateTime.fromMillisecondsSinceEpoch(endMs);
      startDate = s.isAfter(e) ? e : s;
      endDate = s.isAfter(e) ? s : e;
    }

    try {
      final queryWord = starValue > 0 ? '$rawWord ${starValue}users入り' : rawWord;
      final Response response;
      if (popularPreview) {
        response = await apiClient.getPopularPreview(rawWord);
      } else if (sort == 'estimated') {
        Future<Response> fetchFirst(bool f) => apiClient.getSearchIllust(
              queryWord,
              search_target: searchTarget,
              sort: 'date_desc',
              start_date: startDate,
              end_date: endDate,
              bookmark_num: const <int>[],
              search_ai_type: searchAIType,
              force: f,
            );
        if (nextUrl == null) {
          final est = EstimatedPopularity(
            fetchFirst: fetchFirst,
            fetchNext: apiClient.getNext,
          );
          _estimatedSessions[sessionKey] = est;
          if (_estimatedSessions.length > 8) {
            _estimatedSessions.remove(_estimatedSessions.keys.first);
          }
          response = await est.refresh(force);
        } else {
          final est = _estimatedSessions[sessionKey] ??
              EstimatedPopularity(
                fetchFirst: fetchFirst,
                fetchNext: apiClient.getNext,
              );
          response = await est.page(nextUrl);
        }
      } else if (nextUrl != null) {
        response = await apiClient.getNext(nextUrl);
      } else {
        response = await apiClient.getSearchIllust(
          queryWord,
          search_target: searchTarget,
          sort: sort,
          start_date: startDate,
          end_date: endDate,
          bookmark_num: const <int>[],
          search_ai_type: searchAIType,
          force: force,
        );
      }

      final parsed = Recommend.fromJson(response.data);
      final artworks = <Map<String, Object?>>[];
      for (final illust in parsed.illusts) {
        if (_isIllustMuted(illust)) continue;
        if (ugoiraFilter == 1 && illust.type != 'ugoira') continue;
        if (ugoiraFilter == 2 && illust.type == 'ugoira') continue;
        artworks.add(NativeFeedBridge.serializeArtwork(illust));
      }
      return {
        'artworks': artworks,
        if (parsed.nextUrl != null && parsed.nextUrl!.isNotEmpty)
          'nextUrl': parsed.nextUrl,
        'config': _currentFeedConfig(),
        'isPremium': accountStore.now?.isPremium == 1,
      };
    } catch (e) {
      return {
        'error': e.toString(),
        'artworks': const <Map<String, Object?>>[],
        'config': _currentFeedConfig(),
        'isPremium': accountStore.now?.isPremium == 1,
      };
    }
  }

  static Future<Map<String, Object?>> _searchUsers(
    Map<Object?, Object?> args,
  ) async {
    final word = args['word']?.toString().trim() ?? '';
    final nextUrl = args['nextUrl'] is String && (args['nextUrl'] as String).isNotEmpty
        ? args['nextUrl'] as String
        : null;
    if (word.isEmpty && nextUrl == null) {
      return {
        'users': const <Map<String, Object?>>[],
        'config': _currentFeedConfig(),
      };
    }
    try {
      final response = nextUrl != null
          ? await apiClient.getNext(nextUrl)
          : await apiClient.getSearchUser(word);
      final parsed = UserPreviewsResponse.fromJson(response.data);
      return {
        'users': [
          for (final preview in parsed.user_previews)
            if (!preview.is_muted) _serializeUserPreview(preview),
        ],
        if (parsed.next_url != null && parsed.next_url!.isNotEmpty)
          'nextUrl': parsed.next_url,
        'config': _currentFeedConfig(),
      };
    } catch (e) {
      return {
        'error': e.toString(),
        'users': const <Map<String, Object?>>[],
        'config': _currentFeedConfig(),
      };
    }
  }

  static Future<Map<String, Object?>> _fetchQuickView(
    Map<Object?, Object?> args,
  ) async {
    final account = accountStore.now;
    if (account == null) {
      return {
        'loggedIn': false,
        'config': _currentFeedConfig(),
      };
    }
    final uid = int.tryParse(account.userId) ?? 0;
    final tab = args['tab']?.toString() ?? 'bookmark';
    final restrict = args['restrict']?.toString() ?? 'public';
    final tag = args['tag'] is String && (args['tag'] as String).isNotEmpty
        ? args['tag'] as String
        : null;
    final nextUrl = args['nextUrl'] is String && (args['nextUrl'] as String).isNotEmpty
        ? args['nextUrl'] as String
        : null;
    final force = args['force'] == true;

    try {
      if (tab == 'bookmark' || tab == 'activity') {
        final Response response;
        if (nextUrl != null) {
          response = await apiClient.getNext(nextUrl);
        } else if (tab == 'bookmark') {
          response = await apiClient.getBookmarksIllust(uid, restrict, tag);
        } else {
          response = await apiClient.getFollowIllusts(restrict, force: force);
        }
        final parsed = Recommend.fromJson(response.data);
        final artworks = <Map<String, Object?>>[];
        for (final illust in parsed.illusts) {
          if (tab == 'activity' && _isIllustMuted(illust)) continue;
          artworks.add(NativeFeedBridge.serializeArtwork(illust));
        }
        return {
          'loggedIn': true,
          'artworks': artworks,
          if (parsed.nextUrl != null && parsed.nextUrl!.isNotEmpty)
            'nextUrl': parsed.nextUrl,
          'config': _currentFeedConfig(),
        };
      } else if (tab == 'watchlist') {
        final response = nextUrl != null
            ? await apiClient.getNext(nextUrl)
            : await apiClient.watchListManga();
        final parsed = WatchlistMangaModel.fromJson(response.data);
        final seriesList = <Map<String, Object?>>[];
        for (final s in parsed.series) {
          final coverUrl = s.url ?? '';
          final coverLocal = NativeFeedBridge.localPathForUrl(coverUrl);
          final avatarUrl = s.user?.profileImageUrls?.medium ?? '';
          final avatarLocal = NativeFeedBridge.localPathForUrl(avatarUrl);
          seriesList.add({
            'id': s.id,
            'title': s.title,
            'latestContentId': s.latestContentId,
            'count': s.publishedContentCount,
            'updatedAt': s.lastPublishedContentDatetime ?? '',
            'userId': s.user?.id ?? 0,
            'authorName': s.user?.name ?? '',
            if (coverLocal != null) 'coverPath': coverLocal,
            if (coverLocal == null && coverUrl.isNotEmpty) 'coverUrl': coverUrl,
            if (avatarLocal != null) 'avatarPath': avatarLocal,
            if (avatarLocal == null && avatarUrl.isNotEmpty) 'avatarUrl': avatarUrl,
          });
        }
        return {
          'loggedIn': true,
          'series': seriesList,
          if (parsed.nextUrl != null && parsed.nextUrl!.isNotEmpty)
            'nextUrl': parsed.nextUrl,
          'config': _currentFeedConfig(),
        };
      } else {
        // following artists
        final response = nextUrl != null
            ? await apiClient.getNext(nextUrl)
            : await apiClient.getUserFollowing(uid, restrict);
        final parsed = UserPreviewsResponse.fromJson(response.data);
        return {
          'loggedIn': true,
          'users': [
            for (final preview in parsed.user_previews)
              if (!preview.is_muted) _serializeUserPreview(preview),
          ],
          if (parsed.next_url != null && parsed.next_url!.isNotEmpty)
            'nextUrl': parsed.next_url,
          'config': _currentFeedConfig(),
        };
      }
    } catch (e) {
      return {
        'loggedIn': true,
        'error': e.toString(),
        'artworks': const <Map<String, Object?>>[],
        'users': const <Map<String, Object?>>[],
        'series': const <Map<String, Object?>>[],
        'config': _currentFeedConfig(),
      };
    }
  }

  static Future<Map<String, Object?>> _fetchQuickViewBookmarkTags({
    required String restrict,
  }) async {
    final account = accountStore.now;
    if (account == null) return const {'tags': <Map<String, Object?>>[]};
    final uid = int.tryParse(account.userId) ?? 0;
    try {
      final resp = await apiClient.getUserBookmarkTagsIllust(uid, restrict: restrict);
      return {
        'tags': [
          for (final t in resp.bookmarkTags)
            {
              'name': t.name,
              'count': t.count,
            },
        ],
      };
    } catch (_) {
      return const {'tags': <Map<String, Object?>>[]};
    }
  }

  static Future<Map<String, Object?>> _fetchSeriesIllusts(
    Map<Object?, Object?> args,
  ) async {
    final seriesId = int.tryParse('${args['seriesId']}') ?? 0;
    final nextUrl = args['nextUrl'] is String && (args['nextUrl'] as String).isNotEmpty
        ? args['nextUrl'] as String
        : null;
    if (seriesId <= 0 && nextUrl == null) {
      return {'artworks': const <Map<String, Object?>>[], 'config': _currentFeedConfig()};
    }
    try {
      final response = nextUrl != null
          ? await apiClient.getNext(nextUrl)
          : await apiClient.illustSeries(seriesId);
      final parsed = IllustSeriesWithIdModel.fromJson(response.data);
      final detail = parsed.illustSeriesDetail;
      return {
        'title': detail?.title ?? '',
        'caption': detail?.caption ?? '',
        'watchlistAdded': detail?.watchlistAdded ?? false,
        'authorId': detail?.user?.id ?? 0,
        'authorName': detail?.user?.name ?? '',
        'artworks': [
          for (final illust in parsed.illusts ?? const <Illusts>[])
            NativeFeedBridge.serializeArtwork(illust),
        ],
        if (parsed.nextUrl != null && parsed.nextUrl!.isNotEmpty)
          'nextUrl': parsed.nextUrl,
        'config': _currentFeedConfig(),
      };
    } catch (e) {
      return {
        'error': e.toString(),
        'artworks': const <Map<String, Object?>>[],
        'config': _currentFeedConfig(),
      };
    }
  }

  static Uri? _pixivLoginRedirect(Uri uri) {
    if (uri.scheme == 'pixiv') return uri;
    if (uri.scheme == 'https' &&
        uri.host == 'app-api.pixiv.net' &&
        uri.path == '/web/v1/users/auth/pixiv/callback') {
      return Uri(
        scheme: 'pixiv',
        host: 'account',
        path: '/login',
        query: uri.query,
      );
    }
    return null;
  }

  static Future<Map<String, Object?>> _completeNativeOAuth(String rawUrl) async {
    try {
      final parsed = Uri.parse(rawUrl);
      final target = _pixivLoginRedirect(parsed) ?? parsed;
      final code = target.queryParameters['code'];
      if (code == null || code.isEmpty) {
        return {'ok': false, 'error': 'Missing OAuth authorization code'};
      }
      final response = await oAuthClient.code2Token(code);
      final accountResponse = Account.fromJson(response.data).response;
      final user = accountResponse.user;
      final accountProvider = AccountProvider();
      await accountProvider.open();
      await accountProvider.deleteByUserId(user.id);
      final persist = AccountPersist(
        userId: user.id,
        userImage: user.profileImageUrls.px170x170,
        accessToken: accountResponse.accessToken,
        refreshToken: accountResponse.refreshToken,
        deviceToken: '',
        passWord: 'no more',
        name: user.name,
        account: user.account,
        mailAddress: user.mailAddress,
        isPremium: user.isPremium ? 1 : 0,
        xRestrict: user.xRestrict,
        isMailAuthorized: user.isMailAuthorized ? 1 : 0,
      );
      await accountProvider.insert(persist);
      await accountStore.fetch();
      return {
        'ok': true,
        'userId': user.id,
        'name': user.name,
      };
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  static Future<Map<String, Object?>> _loginWithRefreshToken(String token) async {
    try {
      final response = await oAuthClient.postRefreshAuthToken(refreshToken: token);
      final accountResponse = Account.fromJson(response.data).response;
      final user = accountResponse.user;
      final accountProvider = AccountProvider();
      await accountProvider.open();
      await accountProvider.deleteByUserId(user.id);
      final persist = AccountPersist(
        userId: user.id,
        userImage: user.profileImageUrls.px170x170,
        accessToken: accountResponse.accessToken,
        refreshToken: accountResponse.refreshToken,
        deviceToken: '',
        passWord: 'no more',
        name: user.name,
        account: user.account,
        mailAddress: user.mailAddress,
        isPremium: user.isPremium ? 1 : 0,
        xRestrict: user.xRestrict,
        isMailAuthorized: user.isMailAuthorized ? 1 : 0,
      );
      await accountProvider.insert(persist);
      await accountStore.fetch();
      return {
        'ok': true,
        'userId': user.id,
        'name': user.name,
      };
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  static Future<List<Map<String, Object?>>> _fetchDownloadJobs({
    required int status,
    required bool asc,
  }) async {
    try {
      if (status == 1) {
        return [
          for (final e in fetcher.queue
              .where((el) => fetcher.urlPool.contains(el.url)))
            () {
              final job = e.url != null ? fetcher.jobMaps[e.url!] : null;
              final progress = (job != null && (job.max ?? 0) > 0)
                  ? ((job.min ?? 0) / job.max!).clamp(0.0, 1.0)
                  : null;
              return <String, Object?>{
                'id': 0,
                'illustId': e.illusts?.id ?? 0,
                'userId': e.illusts?.user.id ?? 0,
                'title': e.illusts?.title ?? '',
                'userName': e.illusts?.user.name ?? '',
                'fileName': e.fileName ?? '',
                'url': e.url ?? '',
                'status': 1,
                if (progress != null) 'progress': progress,
              };
            }(),
        ];
      }
      final provider = TaskPersistProvider();
      await provider.open();
      final all = await provider.getAllAccount();
      final filtered = status == 10
          ? all
          : all.where((t) => t.status == status).toList();
      if (!asc) {
        filtered.sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));
      }
      return [
        for (final t in filtered.take(120))
          () {
            final job = fetcher.jobMaps[t.url];
            final progress = (job != null && (job.max ?? 0) > 0)
                ? ((job.min ?? 0) / job.max!).clamp(0.0, 1.0)
                : null;
            return <String, Object?>{
              'id': t.id ?? 0,
              'illustId': t.illustId,
              'userId': t.userId,
              'title': t.title,
              'userName': t.userName,
              'fileName': t.fileName,
              'url': t.url,
              'status': t.status,
              if (progress != null) 'progress': progress,
            };
          }(),
      ];
    } catch (_) {
      return const <Map<String, Object?>>[];
    }
  }

  static Future<void> _retryDownloadJob({int? id, String? url}) async {
    try {
      final provider = TaskPersistProvider();
      await provider.open();
      TaskPersist? target;
      if (url != null && url.isNotEmpty) {
        target = await provider.getAccount(url);
      }
      if (target == null && id != null && id > 0) {
        final all = await provider.getAllAccount();
        for (final t in all) {
          if (t.id == id) {
            target = t;
            break;
          }
        }
      }
      if (target == null) return;
      final resp = await apiClient.getIllustDetail(target.illustId);
      final illust = Illusts.fromJson(resp.data['illust']);
      if (target.id != null) {
        await provider.remove(target.id!);
      }
      await saveStore.saveImage(illust);
    } catch (_) {}
  }

  static Future<void> _retryFailedDownloadJobs() async {
    try {
      final provider = TaskPersistProvider();
      await provider.open();
      final all = await provider.getAllAccount();
      final failed = all.where((t) => t.status == 3).take(20).toList();
      for (final task in failed) {
        await _retryDownloadJob(id: task.id, url: task.url);
      }
    } catch (_) {}
  }

  static Future<void> _clearDownloadJobs({required bool onlyCompleted}) async {
    try {
      final provider = TaskPersistProvider();
      await provider.open();
      if (!onlyCompleted) {
        await provider.deleteAll();
        return;
      }
      final all = await provider.getAllAccount();
      for (final t in all) {
        if (t.status == 2 && t.id != null) {
          await provider.remove(t.id!);
        }
      }
    } catch (_) {}
  }

  static Future<Map<String, Object?>> _fetchBoardNotices({
    required bool refresh,
  }) async {
    try {
      if (!refresh && BoardInfo.boardDataLoaded && BoardInfo.boardList.isNotEmpty) {
        return {
          'failed': false,
          'items': [
            for (final b in BoardInfo.boardList)
              {
                'title': b.title,
                'content': b.content,
                'startDate': b.startDate,
                'endDate': b.endDate,
              },
          ],
        };
      }
      final list = await BoardInfo.load();
      BoardInfo.boardList = list;
      BoardInfo.boardDataLoaded = true;
      return {
        'failed': false,
        'items': [
          for (final b in list)
            {
              'title': b.title,
              'content': b.content,
              'startDate': b.startDate,
              'endDate': b.endDate,
            },
        ],
      };
    } catch (_) {
      return const {'failed': true, 'items': <Map<String, Object?>>[]};
    }
  }

  static Future<Map<String, Object?>> _fetchRecommendedManga({
    String? nextUrl,
  }) async {
    try {
      final response = nextUrl != null && nextUrl.isNotEmpty
          ? await apiClient.getNext(nextUrl)
          : await apiClient.getMangaRecommend();
      final parsed = Recommend.fromJson(response.data);
      return {
        'artworks': [
          for (final illust in parsed.illusts)
            if (!_isIllustMuted(illust))
              NativeFeedBridge.serializeArtwork(illust),
        ],
        if (parsed.nextUrl != null && parsed.nextUrl!.isNotEmpty)
          'nextUrl': parsed.nextUrl,
        'config': _currentFeedConfig(),
      };
    } catch (e) {
      return {
        'error': e.toString(),
        'artworks': const <Map<String, Object?>>[],
        'config': _currentFeedConfig(),
      };
    }
  }
}
