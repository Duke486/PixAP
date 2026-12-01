import 'package:flutter/cupertino.dart' as Apple;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/lighting/lighting_page.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/search/estimated_popularity.dart';
import 'package:pixez/page/search/result_illust_list.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

Map<String, dynamic> artwork(int id, [int? bookmarks]) => {
  'id': id,
  'total_bookmarks': bookmarks,
};

Response fixture(List<Map<String, dynamic>> works, String? next) => Response(
  requestOptions: RequestOptions(path: '/search'),
  data: {'illusts': works, 'next_url': next},
);

List<int> ids(Response response) => [
  for (final work in response.data['illusts']) work['id'] as int,
];

void main() {
  test('a short first page is ranked together with subsequent pages', () async {
    final first = fixture([artwork(12, 40), artwork(13)], 'p2');
    final requested = <String>[];
    final search = EstimatedPopularity(
      fetchFirst: (_) async => first,
      fetchNext: (cursor) async {
        requested.add(cursor);
        return switch (cursor) {
          'p2' => fixture([artwork(11, 200), artwork(12, 40)], 'p3'),
          'p3' => fixture([artwork(10, 40), artwork(9, 800)], 'p4'),
          'p4' => fixture([artwork(9, 800), artwork(8, 20)], 'p4'),
          _ => throw StateError('Unexpected cursor'),
        };
      },
    );

    final initial = await search.refresh(false);
    expect(ids(initial), [9, 11, 12, 10, 13]);
    expect(initial.data['next_url'], 'p4');
    expect(requested, ['p2', 'p3']);
    expect(ids(first), [12, 13]);
    expect(first.data['next_url'], 'p2');

    final next = await search.page(initial.data['next_url'] as String);
    expect(ids(next), [8]);
    expect(next.data['next_url'], isNull);
    expect(ids(await search.refresh(true)), [9, 11, 12, 10, 13]);
  });

  test(
    'empty pages consume the request budget and repeated cursors stop paging',
    () async {
      final requested = <String>[];
      final search = EstimatedPopularity(
        fetchFirst: (_) async => fixture([], 'p2'),
        fetchNext: (cursor) async {
          requested.add(cursor);
          return switch (cursor) {
            'p2' => fixture([], 'p3'),
            'p3' => fixture([], 'p4'),
            'p4' => fixture([artwork(1, 9)], 'p2'),
            _ => throw StateError('Unexpected cursor'),
          };
        },
      );

      final initial = await search.refresh(false);
      expect(ids(initial), isEmpty);
      expect(initial.data['next_url'], 'p4');
      expect(requested, ['p2', 'p3']);
      final next = await search.page(initial.data['next_url'] as String);
      expect(ids(next), [1]);
      expect(next.data['next_url'], isNull);
    },
  );

  test(
    'a failed prefetch leaves the first results and the retry cursor',
    () async {
      var fail = true;
      final search = EstimatedPopularity(
        fetchFirst: (force) async {
          expect(force, isTrue);
          return fixture([artwork(1, 1)], 'p2');
        },
        fetchNext: (cursor) async {
          expect(cursor, 'p2');
          if (fail) {
            fail = false;
            throw DioException(requestOptions: RequestOptions(path: cursor));
          }
          return fixture([artwork(1, 1), artwork(2, 2)], null);
        },
      );

      final initial = await search.refresh(true);
      expect(ids(initial), [1]);
      expect(initial.data['next_url'], 'p2');
      final next = await search.page(initial.data['next_url'] as String);
      expect(ids(next), [2]);
      expect(next.data['next_url'], isNull);
    },
  );

  testWidgets(
    'applying estimated sort keeps the search query and paginates an empty batch',
    (tester) async {
      final requests = <RequestOptions>[];
      final original = apiClient.httpClient;
      final mock = Dio(BaseOptions(baseUrl: 'https://app-api.pixiv.net'));
      apiClient.httpClient = mock;
      addTearDown(() {
        apiClient.httpClient = original;
        mock.close();
      });
      mock.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            final offset = int.parse(
              '${options.uri.queryParameters['offset'] ?? 0}',
            );
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  'illusts': [],
                  'next_url': offset < 90
                      ? options.uri
                            .replace(
                              queryParameters: {
                                ...options.uri.queryParameters,
                                'offset': '${offset + 30}',
                              },
                            )
                            .toString()
                      : null,
                },
              ),
            );
          },
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const Scaffold(body: ResultIllustList(word: 'cat')),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));

      final strings = AppLocalizations.of(
        tester.element(find.byType(LightingList)),
      )!;
      await tester.tap(find.byIcon(Apple.CupertinoIcons.calendar));
      await tester.pumpAndSettle();
      await tester.tap(find.text(strings.date_preset_1week));
      await tester.pumpAndSettle();
      final dates = requests.last.uri.queryParameters;
      expect(dates['start_date'], isNotNull);
      expect(dates['end_date'], isNotNull);

      await tester.tap(find.byIcon(Apple.CupertinoIcons.slider_horizontal_3));
      await tester.pumpAndSettle();
      await tester.tap(find.text(strings.exact_match_for_tag));
      final estimated = find.text(strings.estimated_popularity);
      await tester.ensureVisible(estimated);
      await tester.tap(estimated);
      await tester.tap(find.text(strings.apply));
      await tester.pumpAndSettle();

      final searchRequests = requests.skip(2);
      if (searchRequests.length == 3) {
        await tester.drag(find.byType(LightingList), const Offset(0, -440));
        await tester.pumpAndSettle();
      }
      expect(searchRequests.map((r) => r.uri.queryParameters['offset']), [
        null,
        '30',
        '60',
        '90',
      ]);
      for (final request in searchRequests) {
        expect(request.uri.queryParameters, containsPair('word', 'cat'));
        expect(request.uri.queryParameters, containsPair('sort', 'date_desc'));
        expect(
          request.uri.queryParameters,
          containsPair('search_target', 'exact_match_for_tags'),
        );
        expect(
          request.uri.queryParameters,
          containsPair('start_date', dates['start_date']),
        );
        expect(
          request.uri.queryParameters,
          containsPair('end_date', dates['end_date']),
        );
      }
    },
  );
}
