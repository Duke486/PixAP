import 'dart:collection';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/spotlight_response.dart';
import 'package:pixez/models/trend_tags.dart';
import 'package:pixez/models/user_preview.dart';

/// Shared Dart ↔ Native feed bridge for iOS native `UICollectionView` screens
/// (`HomeFeedViewController`, `RankingViewController`, `SearchViewController`,
/// `ArtworkDetailViewController`, `SpotlightArticleViewController`, and
/// `HistoryViewController`).
class NativeFeedBridge {
  static const homeChannel = MethodChannel('pixez/homeFeed');
  static const rankingChannel = MethodChannel('pixez/rankingFeed');
  static const searchChannel = MethodChannel('pixez/searchFeed');
  static final _demoImagePattern = RegExp(r'^http://127\.0\.0\.1:\d+/demo/(\d{1,2})\.png$');

  static final LinkedHashMap<int, Illusts> _illustCache = LinkedHashMap<int, Illusts>();
  static final LinkedHashMap<int, SpotlightArticle> _spotlightCache =
      LinkedHashMap<int, SpotlightArticle>();

  static bool get supported => Platform.isIOS;

  static void cacheIllust(Illusts illust) {
    _illustCache.remove(illust.id);
    _illustCache[illust.id] = illust;
    while (_illustCache.length > 800) {
      _illustCache.remove(_illustCache.keys.first);
    }
  }

  static Illusts? cachedIllust(int id) => _illustCache[id];

  static void cacheSpotlight(SpotlightArticle article) {
    _spotlightCache.remove(article.id);
    _spotlightCache[article.id] = article;
    while (_spotlightCache.length > 200) {
      _spotlightCache.remove(_spotlightCache.keys.first);
    }
  }

  static SpotlightArticle? cachedSpotlight(int id) => _spotlightCache[id];

  static String? localPathForUrl(String? url) => _localPath(url);

  static String? _localPath(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('assets/')) return url;
    final match = _demoImagePattern.firstMatch(url);
    if (match != null) return 'assets/demo/landscape-${match.group(1)}.png';
    return null;
  }

  static Map<String, Object?> serializeArtwork(Illusts illust, {bool? isBookmarked}) {
    cacheIllust(illust);
    final preview = illust.cardPreviewUrl;
    final local = _localPath(preview);
    return {
      'id': illust.id,
      'title': illust.title,
      'authorName': illust.user.name,
      'authorId': illust.user.id,
      if (local != null) 'imagePath': local,
      if (local == null && preview.isNotEmpty) 'imageUrl': preview,
      'width': illust.width,
      'height': illust.height,
      'pageCount': illust.pageCount,
      'isBookmarked': isBookmarked ?? illust.isBookmarked,
      'isAI': illust.illustAIType == 2,
      'isUgoira': illust.type == 'ugoira',
      'isMuted': illust.isMuted,
      'isNsfw': illust.isNsfw,
      'tags': [for (final t in illust.tags) t.name],
    };
  }

  static Map<String, Object?> serializeSpotlight(SpotlightArticle article) {
    cacheSpotlight(article);
    final local = _localPath(article.thumbnail);
    final dt = article.publishDate.toLocal();
    final pub =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    return {
      'id': article.id,
      'title': article.title,
      'pureTitle': article.pureTitle,
      'publishDate': pub,
      if (article.category != null && article.category!.isNotEmpty)
        'category': article.category,
      if (article.subcategoryLabel != null &&
          article.subcategoryLabel!.isNotEmpty)
        'subcategoryLabel': article.subcategoryLabel,
      if (local != null) 'thumbnailPath': local,
      if (local == null && article.thumbnail.isNotEmpty)
        'thumbnailUrl': article.thumbnail,
      'articleUrl': article.articleUrl,
    };
  }

  static Map<String, Object?> serializeUser(UserPreviews preview) {
    final url = preview.user.profileImageUrls.medium;
    final local = _localPath(url);
    return {
      'id': preview.user.id,
      'name': preview.user.name,
      if (local != null) 'avatarPath': local,
      if (local == null && url.isNotEmpty) 'avatarUrl': url,
    };
  }

  static Map<String, Object?> serializeTrendTag(TrendTags tag) {
    final url = tag.illust.imageUrls.squareMedium;
    final local = _localPath(url);
    return {
      'tag': tag.tag,
      if (tag.translatedName != null && tag.translatedName!.isNotEmpty)
        'translatedName': tag.translatedName,
      if (local != null) 'imagePath': local,
      if (local == null && url.isNotEmpty) 'imageUrl': url,
    };
  }

  static Map<String, Object?> displayConfig({required int columns, bool pureImageMode = false}) => {
    'columns': columns < 1 ? 2 : columns,
    'pureImageMode': pureImageMode,
    'showAIBadge': userSetting.feedAIBadge,
    'nsfwMode': userSetting.nsfwDisplayMode.name,
  };
}
