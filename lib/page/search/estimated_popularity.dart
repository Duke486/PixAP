import 'package:dio/dio.dart';

/// Ranks a bounded window of the original search by actual bookmark count.
class EstimatedPopularity {
  EstimatedPopularity({required this.fetchFirst, required this.fetchNext});

  final Future<Response> Function(bool force) fetchFirst;
  final Future<Response> Function(String cursor) fetchNext;
  static const _pagesPerBatch = 3;
  final _seen = <int>{};
  final _visited = <String>{};

  Future<Response> refresh(bool force) async =>
      _rankBatch(await fetchFirst(force));

  Future<Response> page(String cursor) async =>
      _rankBatch(await fetchNext(cursor), cursor: cursor);

  Future<Response> _rankBatch(Response first, {String? cursor}) async {
    final refreshing = cursor == null;
    final visited = <String>{if (cursor != null) cursor};
    final works = <int, Map<String, dynamic>>{};
    final firstPayload = first.data as Map<String, dynamic>;
    var payload = firstPayload;
    String? next;

    for (var page = 0; page < _pagesPerBatch; page++) {
      for (final item in payload['illusts'] as List) {
        final work = item as Map<String, dynamic>;
        final id = work['id'] as int;
        if (refreshing || !_seen.contains(id)) {
          works.putIfAbsent(id, () => work);
        }
      }

      next = payload['next_url'] as String?;
      if (next == null ||
          next.isEmpty ||
          visited.contains(next) ||
          (!refreshing && _visited.contains(next))) {
        next = null;
        break;
      }
      if (page == _pagesPerBatch - 1) break;

      try {
        final response = await fetchNext(next);
        payload = response.data as Map<String, dynamic>;
      } on DioException {
        // Keep results already available and retry this cursor on load more.
        if (works.isEmpty) rethrow;
        break;
      }
      visited.add(next);
    }

    final ranked = works.values.toList()
      ..sort((a, b) {
        final bookmarks = (b['total_bookmarks'] as int? ?? 0).compareTo(
          a['total_bookmarks'] as int? ?? 0,
        );
        return bookmarks != 0
            ? bookmarks
            : (b['id'] as int).compareTo(a['id'] as int);
      });
    if (refreshing) {
      _seen.clear();
      _visited.clear();
    }
    _seen.addAll(works.keys);
    _visited.addAll(visited);
    return Response(
      requestOptions: first.requestOptions,
      data: {
        ...firstPayload,
        'illusts': ranked,
        'next_url': next,
      },
      headers: first.headers,
      statusCode: first.statusCode,
      statusMessage: first.statusMessage,
      isRedirect: first.isRedirect,
      redirects: first.redirects,
      extra: first.extra,
    );
  }
}
