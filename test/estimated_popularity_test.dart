import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/search/estimated_popularity.dart';

Response fixture(List<int> ids, String? next) => Response(
  requestOptions: RequestOptions(path: '/search'),
  data: {
    'illusts': [
      for (final id in ids) {'id': id, 'total_bookmarks': id},
    ],
    'next_url': next,
  },
);

void main() {
  test(
    'tiers paginate, skip repeated IDs and cursors, and include untagged art',
    () async {
      final search = EstimatedPopularity(
        fetchTier: (threshold) async => switch (threshold) {
          10000 => fixture([], null),
          1000 => fixture([5, 8, 5], 'p2'),
          100 => fixture([8], null),
          _ => fixture([2], null),
        },
        fetchNext: (_) async => fixture([8, 6], 'p2'),
      );
      final ids = <int>[];
      var page = await search.refresh(false);
      while (true) {
        ids.addAll(
          (page.data['illusts'] as List).map((art) => art['id'] as int),
        );
        final next = page.data['next_url'];
        if (next == null) break;
        page = await search.page(next);
      }
      expect(ids, [8, 5, 6, 2]);
      expect((await search.refresh(true)).data['illusts'], hasLength(2));
    },
  );

  test(
    'a failed next request can be retried without dropping results',
    () async {
      var fail = true;
      final search = EstimatedPopularity(
        minimum: 500,
        fetchTier: (count) async {
          expect(count, 500);
          return fixture([1], 'p2');
        },
        fetchNext: (_) async {
          if (fail) {
            fail = false;
            throw StateError('offline');
          }
          return fixture([1, 2], null);
        },
      );
      await search.refresh(false);
      await expectLater(search.page('p2'), throwsStateError);
      final recovered = await search.page('p2');
      expect(recovered.data['illusts'].single['id'], 2);
      expect(recovered.data['next_url'], isNull);
    },
  );
}
