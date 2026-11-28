import 'package:dio/dio.dart';

/// Pixiv users attach bookmark milestones as tags. Exhaust higher milestones
/// first, then include untagged results so a small search can still find art.
class EstimatedPopularity {
  EstimatedPopularity({
    required this.fetchTier,
    required this.fetchNext,
    int minimum = 0,
  }) : _tiers = minimum > 0 ? [minimum] : const [10000, 1000, 100, 0];

  final Future<Response> Function(int) fetchTier;
  final Future<Response> Function(String) fetchNext;
  final List<int> _tiers;
  final _seen = <int>{};
  final _visited = <String>{};
  int _tier = 0;
  static const _nextTier = 'next-tier';

  Future<Response> refresh(bool force) {
    _tier = 0;
    _seen.clear();
    _visited.clear();
    return page(_nextTier);
  }

  Future<Response> page(String cursor) async {
    var tier = _tier;
    String? next = cursor;
    final visited = <String>{};
    while (true) {
      final response = next == _nextTier
          ? await fetchTier(_tiers[tier])
          : await fetchNext(next!);
      visited.add('$tier:$next');
      final payload = Map<String, dynamic>.from(response.data);
      final ids = <int>{};
      final fresh = (payload['illusts'] as List).where((item) {
        final id = item['id'] as int;
        return !_seen.contains(id) && ids.add(id);
      }).toList();
      next = payload['next_url'] as String?;
      if (next == null ||
          next.isEmpty ||
          _visited.contains('$tier:$next') ||
          visited.contains('$tier:$next')) {
        tier++;
        next = tier < _tiers.length ? _nextTier : null;
      }
      if (fresh.isEmpty && next != null) continue;
      fresh.sort(
        (a, b) => (b['total_bookmarks'] as int? ?? 0).compareTo(
          a['total_bookmarks'] as int? ?? 0,
        ),
      );
      _seen.addAll(ids);
      _visited.addAll(visited);
      _tier = tier;
      response.data = {...payload, 'illusts': fresh, 'next_url': next};
      return response;
    }
  }
}
