import 'package:flutter/services.dart';
import 'package:pixez/bridge/native_apple_platform.dart';

/// Minimal bridge kept ONLY for the lazy Flutter Novel engine (until P5) so tapping
/// embedded artworks, artists, tags, or Pixivision links inside a novel opens our
/// pure-Swift native screens via `LazyFlutterNovelPresenter`'s `pixez/rootShell` handler.
class NativeArtworkDetailBridge {
  static const _rootShell = MethodChannel('pixez/rootShell');

  static Future<void> openWebView({required String url, String? title, bool isAuth = false}) async {
    await NativeApplePlatform.openUrl(url, inApp: true);
  }

  static Future<void> openSingleArtworkById(
    int id, {
    String? title,
    String? authorName,
    int? authorId,
  }) async {
    await _rootShell.invokeMethod<void>('openArtworkById', {
      'id': id,
      if (title != null) 'title': title,
      if (authorName != null) 'authorName': authorName,
      if (authorId != null) 'authorId': authorId,
    });
  }

  static Future<void> openUserProfile(int userId, {String? name}) async {
    await _rootShell.invokeMethod<void>('openUserProfile', {
      'id': userId,
      if (name != null) 'name': name,
    });
  }

  static Future<void> openSearchResult({required String word}) async {
    await _rootShell.invokeMethod<void>('openSearchResult', {'word': word});
  }

  static Future<void> openSpotlightByUrl(String articleUrl, {String? title}) async {
    final match = RegExp(r'/a/(\d+)').firstMatch(articleUrl);
    final id = int.tryParse(match?.group(1) ?? '') ?? 0;
    await _rootShell.invokeMethod<void>('openSpotlight', {
      'id': id,
      'title': title ?? (id > 0 ? 'Pixivision #$id' : 'Pixivision'),
      'articleUrl': articleUrl,
    });
  }
}
