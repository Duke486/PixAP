import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:mobx/mobx.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/models/user_preview.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/hello/setting/demo_mode.dart';

part 'painter_list_store.g.dart';

class PainterListStore = _PainterListStoreBase with _$PainterListStore;

abstract class _PainterListStoreBase with Store {
  ObservableList<UserPreviews> users = ObservableList();
  FutureGet source;
  String? cacheKey;
  String? nextUrl;
  final EasyRefreshController _controller;

  _PainterListStoreBase(this._controller, this.source);

  String? _resolvedCacheKey() {
    final key = cacheKey;
    if (key == null || key.isEmpty) return null;
    final prefix = DemoMode.active ? 'demo' : 'live';
    return 'painter_cache_v1.$prefix.$key';
  }

  void restoreCacheIfAvailable() {
    final fullKey = _resolvedCacheKey();
    if (fullKey == null) return;
    final raw = Prefer.getString(fullKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final parsed = UserPreviewsResponse.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (parsed.user_previews.isNotEmpty) {
        nextUrl = parsed.next_url;
        users.clear();
        users.addAll(parsed.user_previews);
      }
    } catch (_) {}
  }

  bool _lock = false;
  @action
  Future<bool> fetch() async {
    if (_lock) return false;
    _lock = true;
    try {
      Response response = await source();
      UserPreviewsResponse userPreviewsResponse =
          UserPreviewsResponse.fromJson(response.data);
      final fullKey = _resolvedCacheKey();
      if (fullKey != null && response.data != null) {
        try {
          final encoded = response.data is String
              ? response.data as String
              : jsonEncode(response.data);
          unawaited(Prefer.setString(fullKey, encoded));
        } catch (_) {}
      }
      nextUrl = userPreviewsResponse.next_url;
      final results = userPreviewsResponse.user_previews;
      users.clear();
      users.addAll(results);
      _controller.finishRefresh(IndicatorResult.success);
      return true;
    } catch (e) {
      _controller.finishRefresh(IndicatorResult.fail);
      return false;
    } finally {
      _lock = false;
    }
  }

  @action
  Future<bool> next() async {
    if (_lock) return false;
    _lock = true;
    try {
      if (nextUrl != null && nextUrl!.isNotEmpty) {
        try {
          Response response = await apiClient.getNext(nextUrl!);
          UserPreviewsResponse userPreviewsResponse =
              UserPreviewsResponse.fromJson(response.data);
          nextUrl = userPreviewsResponse.next_url;
          final results = userPreviewsResponse.user_previews;
          users.addAll(results);
          _controller.finishLoad(IndicatorResult.success);
          return true;
        } catch (e) {
          _controller.finishLoad(IndicatorResult.fail);
          return false;
        }
      } else {
        _controller.finishLoad(IndicatorResult.noMore);
        return true;
      }
    } finally {
      _lock = false;
    }
  }
}
