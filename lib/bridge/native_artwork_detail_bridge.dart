import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pixez/bridge/native_feed_bridge.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/hoster.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/ban_illust_id.dart';
import 'package:pixez/models/comment_response.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_persist.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/models/spotlight_response.dart';
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:pixez/page/history/history_store.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/report/report_items_page.dart';
import 'package:pixez/page/search/result_page.dart';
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

  static void attach(BuildContext context) {
    _activeContext = context;
    if (!Platform.isIOS || _installed) return;
    _installed = true;
    _channel.setMethodCallHandler(_handleCall);
  }

  /// Opens the native `ArtworkPagerViewController` directly from any Flutter
  /// card or list (Quick View, Search Results, Bookmarks, Novel/Series links,
  /// etc.), eliminating all legacy Flutter `IllustLightingPage` routes on iOS.
  static Future<void> openArtworkPager({
    required List<Illusts> illusts,
    required int initialIndex,
  }) async {
    if (!Platform.isIOS || illusts.isEmpty) return;
    final items = [
      for (final item in illusts) NativeFeedBridge.serializeArtwork(item),
    ];
    final clampedIndex = initialIndex.clamp(0, items.length - 1);
    await _rootShellChannel.invokeMethod<void>('openArtworkPager', {
      'items': items,
      'initialIndex': clampedIndex,
      'nsfwMode': userSetting.nsfwDisplayMode.name,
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
        final id = call.arguments;
        if (id is int) return _fetchRelated(id);
        return const <Map<String, Object?>>[];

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
        final ctx = _activeContext;
        if (tag is String && tag.isNotEmpty && ctx != null && ctx.mounted) {
          Navigator.of(ctx, rootNavigator: true).push(
            CupertinoPageRoute<void>(builder: (_) => ResultPage(word: tag)),
          );
        }
        return null;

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
      final pages = <Map<String, Object?>>[];
      if (illust.metaPages.isNotEmpty) {
        for (var i = 0; i < illust.metaPages.length; i++) {
          final page = illust.metaPages[i];
          final detailUrl = isManga
              ? illust.managaDetailImageUrl(i)
              : illust.illustDetailImageUrl(i);
          final lowPreviewUrl =
              i == 0 ? illust.cardPreviewUrl : (page.imageUrls?.medium ?? detailUrl);
          final origUrl = page.imageUrls?.original ?? detailUrl;
          pages.add({
            'lowPreviewPath': _localDemoAsset(lowPreviewUrl),
            'lowPreviewUrl': lowPreviewUrl,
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
        final lowPreviewUrl = illust.cardPreviewUrl;
        final origUrl = illust.metaSinglePage?.originalImageUrl ?? detailUrl;
        pages.add({
          'lowPreviewPath': _localDemoAsset(lowPreviewUrl),
          'lowPreviewUrl': lowPreviewUrl,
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

  static Future<List<Map<String, Object?>>> _fetchRelated(int id) async {
    try {
      final relatedResp = await apiClient.getIllustRelated(id);
      final relatedIllusts = Recommend.fromJson(relatedResp.data).illusts;
      return [
        for (final rel in relatedIllusts.take(12))
          if (!rel.hateByUser()) NativeFeedBridge.serializeArtwork(rel),
      ];
    } catch (_) {
      return const <Map<String, Object?>>[];
    }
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
        final imgUrl = am.showImage ?? '';
        final avatarUrl = am.userImage ?? '';
        works.add({
          'id': artId,
          'title': am.title ?? '',
          'authorName': am.user ?? '',
          'authorId': userId,
          'imagePath': _localDemoAsset(imgUrl),
          'imageUrl': imgUrl,
          'avatarPath': _localDemoAsset(avatarUrl),
          'avatarUrl': avatarUrl,
        });
      }
      return {
        'description': (store.description ?? '').trim(),
        'loadFailed': store.loadFailed,
        'nsfwMode': userSetting.nsfwDisplayMode.name,
        'works': works,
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
}
