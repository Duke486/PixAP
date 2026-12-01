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
import 'package:pixez/models/recommend.dart';
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/report/report_items_page.dart';
import 'package:pixez/page/search/result_page.dart';

/// Handles all method-channel calls from Phase 4's native
/// `ArtworkDetailViewController` & `ArtworkZoomViewController` over
/// `pixez/artworkDetail`.
class NativeArtworkDetailBridge {
  static const MethodChannel _channel = MethodChannel('pixez/artworkDetail');
  static BuildContext? _activeContext;
  static bool _installed = false;

  static void attach(BuildContext context) {
    _activeContext = context;
    if (!Platform.isIOS || _installed) return;
    _installed = true;
    _channel.setMethodCallHandler(_handleCall);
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

      case 'postComment':
        final args = call.arguments;
        if (args is Map) {
          final id = args['id'];
          final comment = args['comment'];
          final parentId = args['parentCommentId'] is int ? args['parentCommentId'] as int : null;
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
          final workType = args['workType'] is String ? args['workType'] as String : 'illust';
          final restrict = args['restrict'] is String ? args['restrict'] as String : 'public';
          if (id is int) {
            return _fetchUserProfile(id, workType: workType, restrict: restrict);
          }
        }
        return null;

      case 'fetchDetail':
        final id = call.arguments;
        if (id is int) return _fetchDetail(id);
        return null;

      case 'bookmark':
        final args = call.arguments;
        if (args is Map) {
          final id = args['id'];
          final isPrivate = args['private'] == true;
          if (id is int) {
            final store = IllustStore(id, null);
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
          await const MethodChannel('pixez/rootShell')
              .invokeMethod<void>('openUserProfile', authorId);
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
    try {
      final response = await apiClient.getIllustDetail(id);
      return Illusts.fromJson(response.data['illust']);
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, Object?>?> _fetchUserProfile(
    int id, {
    required String workType,
    required String restrict,
  }) async {
    try {
      final userResp = await apiClient.getUser(id);
      final detail = UserDetail.fromJson(userResp.data);
      List<Illusts> works = [];
      List<Illusts> bookmarks = [];
      try {
        final worksResp = await apiClient.getUserIllusts(id, workType);
        works = Recommend.fromJson(worksResp.data).illusts;
      } catch (_) {}
      try {
        final bookResp = await apiClient.getBookmarksIllust(id, restrict, null);
        bookmarks = Recommend.fromJson(bookResp.data).illusts;
      } catch (_) {}

      final avatarUrl = detail.user.profileImageUrls.medium;
      final bannerUrl = detail.profile.background_image_url ??
          (works.isNotEmpty ? works.first.cardPreviewUrl : '');
      final isMe = accountStore.now?.userId == id.toString();
      final isPad = _activeContext != null &&
          MediaQuery.sizeOf(_activeContext!).shortestSide >= 600;
      final cols = isPad
          ? userSetting.hCrossCount
          : userSetting.crossCount;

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
        'bookmarks': [for (final b in bookmarks) NativeFeedBridge.serializeArtwork(b)],
      };
    } catch (_) {
      return null;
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
      final response = await apiClient.getIllustDetail(id);
      final illust = Illusts.fromJson(response.data['illust']);
      List<Illusts> relatedIllusts = [];
      try {
        final relatedResp = await apiClient.getIllustRelated(id);
        relatedIllusts = Recommend.fromJson(relatedResp.data).illusts;
      } catch (_) {}

      final pages = <Map<String, Object?>>[];
      if (illust.metaPages.isNotEmpty) {
        for (final page in illust.metaPages) {
          final previewUrl = page.imageUrls?.large ?? page.imageUrls?.medium ?? '';
          final origUrl = page.imageUrls?.original ?? previewUrl;
          pages.add({
            'previewPath': _localDemoAsset(previewUrl),
            'previewUrl': previewUrl,
            'originalPath': _localDemoAsset(origUrl),
            'originalUrl': origUrl,
            'width': illust.width,
            'height': illust.height,
          });
        }
      } else {
        final previewUrl = illust.imageUrls.large.isNotEmpty
            ? illust.imageUrls.large
            : illust.imageUrls.medium;
        final origUrl = illust.metaSinglePage?.originalImageUrl ?? previewUrl;
        pages.add({
          'previewPath': _localDemoAsset(previewUrl),
          'previewUrl': previewUrl,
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
        'createDate': illust.createDate.length >= 10
            ? illust.createDate.substring(0, 10)
            : illust.createDate,
        'width': illust.width,
        'height': illust.height,
        'isAI': illust.illustAIType == 2,
        'isUgoira': illust.type == 'ugoira',
        'isNsfw': illust.isNsfw,
        'nsfwMode': userSetting.nsfwDisplayMode.name,
        'pages': pages,
        'tags': [
          for (final tag in illust.tags)
            {
              'name': tag.name,
              'translatedName': tag.translatedName,
            },
        ],
        if (ugoiraFrames != null) 'ugoiraFrames': ugoiraFrames,
        'related': [
          for (final rel in relatedIllusts.take(8))
            NativeFeedBridge.serializeArtwork(rel),
        ],
      };
    } catch (_) {
      return null;
    }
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
