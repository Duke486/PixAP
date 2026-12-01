import 'dart:convert';
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:dio/dio.dart';
import 'package:pixez/models/account.dart' show AccountPersist;
import 'package:pixez/models/amwork.dart';

typedef Json = Map<String, dynamic>;

class DemoCatalog extends Interceptor {
  static final instance = DemoCatalog();
  static const names = ['晴川', '小舟', '山野手记', '林间来信', '海盐', '谷雨', '白岸', '晚风'];
  static const subjects = [
    '湖边的早晨',
    '山间散步',
    '海岸日记',
    '林中的光',
    '城市一角',
    '午后花园',
    '风经过旷野',
    '雨后街道',
    '远山来信',
    '树影之间',
    '旅途片段',
    '黄昏时分',
    '清晨的植物观察 · Morning Botanical Notes',
    '沿着海岸线的速写 · Sketching Along the Coastline',
    '窗边与远山的季节记录 · Seasonal Notes from the Window',
    '雨後の午後 · Afternoon Walk Along the Quiet Lakeside Path & Botanical Garden Sketchbook',
  ];
  static const themes = [
    '日常',
    '风景',
    '插画',
    '水彩',
    '素描',
    '速写',
    '旅行',
    '散步',
    '海边',
    '湖畔',
    '山间',
    '森林',
    '花园',
    '街道',
    '黄昏',
    '清晨',
    '雨后的天空',
    '窗边的光',
    '远山与云',
    '安静的午后',
    '植物观察',
    '城市漫步',
    '季节记录',
    '手帐插画',
    '野花与草地',
    '湖畔散步',
  ];
  static const longTitles = [
    '雨後の午後 · Afternoon Walk Along the Quiet Lakeside Path & Botanical Garden Sketchbook',
    '花と光の記録 · A Field Notebook of Wildflowers, Morning Mist and Distant Hills',
    '海辺の手紙 · Letters from the Shore, Wind over the Tide Pools and a Slow Sunset',
    '森の呼吸 · Breathing with the Forest: Sketches of Moss, Ferns and Filtered Light',
  ];
  static const date = '2026-04-18T09:30:00+09:00';
  final ids = List.generate(72, (i) => i + 1);
  final bookmarks = {1, 3, 5, 8, 11, 14, 17, 23, 29};
  final novelBookmarks = {2, 4, 9, 13, 18, 28};
  final following = {2, 3, 4, 6, 8};
  final watched = {1, 2, 4, 5, 7};
  bool restricted = false;
  bool showAi = true;
  final comments = <String, List<Json>>{};
  String photo(int id, int w, int h) => DemoMode.image(id % 32);
  String avatar(int id) => DemoMode.image(32 + (id - 1) % 4);
  String title(int id) {
    if (id % 6 == 4) return longTitles[(id ~/ 6) % longTitles.length];
    return '${subjects[id % subjects.length]} · ${(id - 1) ~/ subjects.length + 1}';
  }
  int author(int id) => (id - 1) % names.length + 1;
  Json user(int id) => {
    'id': id,
    'name': names[(id - 1) % names.length],
    'account': 'studio$id',
    'comment': const [
      '散步时记录四季的颜色。',
      '喜欢去海边看日落。',
      '闲下来就往山里走。',
      '收集旅途中遇到的小故事。',
      '在街角找灵感。',
      '写一点花草和天气。',
      '把周末留给相机。',
      '偶尔写写散步日记。',
    ][(id - 1) % names.length],
    'profile_image_urls': {'medium': avatar(id)},
    'is_followed': following.contains(id),
    'is_access_blocking_user': false,
  };
  AccountPersist demoAccount(int id) => AccountPersist.fromJson({
    'id': id,
    'user_id': '$id',
    'name': names[id - 1],
    'account': 'studio$id',
    'user_image': avatar(id),
    'device_token': '',
    'access_token': '',
    'refresh_token': '',
    'password': '',
    'mail_address': 'studio$id@example.invalid',
    'is_premium': 0,
    'is_mail_authorized': 0,
    'x_restrict': 0,
  });
  static (int, int) _illustSize(int id) => switch (id % 8) {
    0 => (1200, 720), // 横图，瀑布流按宽度裁切
    1 => (800, 1160), // 竖图
    2 => (900, 900), // 方图
    3 => (800, 2600), // 超长条图，触发卡片方形裁切
    4 => (1200, 800), // 4:3 横图
    5 => (960, 1200), // 4:5 竖图
    6 => (1080, 1080), // 大尺寸方图
    _ => (1000, 700), // 10:7 横图
  };
  Json work(int id, {bool novel = false}) {
    final multiPage = !novel && id % 5 == 0;
    final pageCount = multiPage ? (id % 10 == 0 ? 4 : 3) : 1;
    final ai = !novel && !multiPage && id % 7 == 0;
    final ugoira = !novel && !multiPage && id % 11 == 0;
    final (width, height) = novel
        ? (800, 1080)
        : multiPage
            ? (800, 1160)
            : _illustSize(id);
    final image = photo(id, width, height);
    final subject = subjects[id % subjects.length];
    final primaryTag = themes[id % themes.length];
    final secondaryTag = themes[(id + 7) % themes.length];
    return {
      'id': id,
      'title': title(id),
      'caption': '这一篇记录的是$subject。',
      'type': ugoira ? 'ugoira' : 'illust',
      'user': user(author(id)),
      'image_urls': {
        'square_medium': photo(id, 400, 400),
        'medium': image,
        'large': image,
      },
      'tags': [
        {
          'name': primaryTag,
          'translated_name': '日常',
          'added_by_uploaded_user': true,
        },
        {
          'name': subject,
          'translated_name': '风景',
          'added_by_uploaded_user': false,
        },
        {
          'name': secondaryTag,
          'translated_name': '插画',
          'added_by_uploaded_user': false,
        },
      ],
      'tools': ['相机'],
      'create_date': date,
      'page_count': pageCount,
      'width': width,
      'height': height,
      'restrict': 0,
      'x_restrict': 0,
      'sanity_level': 2,
      'meta_single_page': multiPage
          ? <String, dynamic>{}
          : {'original_image_url': image},
      'meta_pages': multiPage
          ? [
              for (var page = 0; page < pageCount; page++)
                {
                  'image_urls': {
                    'square_medium': photo(id + page, 400, 400),
                    'medium': photo(id + page, width, height),
                    'large': photo(id + page, width, height),
                    'original': photo(id + page, width, height),
                  },
                },
            ]
          : <Json>[],
      'total_view': 300 + id,
      'total_bookmarks': 42,
      'total_comments': 4,
      'visible': true,
      'is_bookmarked': (novel ? novelBookmarks : bookmarks).contains(id),
      'is_muted': false,
      'illust_ai_type': ai ? 2 : 1,
      if (novel) ...{
        'series': {'id': author(id), 'title': '四季手记'},
        'is_original': true,
        'text_length': 68,
        'is_mypixiv_only': false,
        'is_x_restricted': false,
        'novel_ai_type': 1,
      },
    };
  }

  AmWork articleWork(int id) => AmWork()
    ..title = title(id)
    ..user = user(author(id))['name']
    ..userLink = 'https://www.pixiv.net/users/${author(id)}'
    ..arworkLink = 'https://www.pixiv.net/artworks/$id'
    ..showImage = photo(id, 800, 640)
    ..userImage = avatar(author(id));

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final data = respond(options.uri.path, {
      ...options.uri.queryParameters,
      if (options.data is Map) ...Map<String, dynamic>.from(options.data),
    });
    handler.resolve(
      Response(
        requestOptions: options,
        statusCode: 200,
        data: data is String ? data : jsonDecode(jsonEncode(data)),
      ),
    );
  }

  dynamic respond(String path, Json params) {
    int number(String key) => int.tryParse('${params[key]}') ?? 1;
    final novel = path.contains('novel');
    final id = number(novel ? 'novel_id' : 'illust_id');
    final uid = number('user_id');
    final saved = novel ? novelBookmarks : bookmarks;
    if (path.contains('restricted-mode-settings')) {
      if (params.containsKey('is_restricted_mode_enabled'))
        restricted = params['is_restricted_mode_enabled'].toString() == 'true';
      return {'is_restricted_mode_enabled': restricted};
    }
    if (path.contains('ai-show-settings')) {
      if (params.containsKey('show_ai'))
        showAi = params['show_ai'].toString() == 'true';
      return {'show_ai': showAi};
    }
    if (path.endsWith('/follow/detail'))
      return {
        'follow_detail': {
          'is_followed': following.contains(uid),
          'restrict': 'public',
        },
      };
    if (path.contains('/watchlist/')) {
      final sid = number('series_id');
      if (path.endsWith('/add')) watched.add(sid);
      if (path.endsWith('/delete')) watched.remove(sid);
      return {
        'series': [
          for (final i in watched)
            {
              'id': i,
              'title': title(i),
              'user': user(author(i)),
              'latest_content_id': i,
              'published_content_count': 8,
              'url': photo(i, 600, 400),
              'last_published_content_datetime': date,
            },
        ],
        'next_url': null,
      };
    }
    if (path.contains('illust/series') || path.contains('illust-series/')) {
      final sid = number('illust_series_id');
      return {
        'illust_series_detail': {
          'id': sid,
          'title': title(sid),
          'create_date': date,
          'caption': '四季摄影手记',
          'user': user(1),
          'series_work_count': 8,
          'watchlist_added': watched.contains(sid),
        },
        'illust_series_first_illust': work(sid),
        'illusts': [for (final i in ids.take(8)) work(i)],
        'next_url': null,
      };
    }
    final collection = novel ? 'novels' : 'illusts';
    if (path.endsWith('/autocomplete')) {
      final word = params['word']?.toString().trim().toLowerCase() ?? '';
      final matched = word.isEmpty
          ? themes
          : [
              ...themes.where((tag) => tag.toLowerCase().contains(word)),
              ...subjects.where((tag) => tag.toLowerCase().contains(word)),
            ];
      final suggestions = matched.isEmpty ? themes.take(10) : matched;
      return {
        'tags': [
          for (final name in suggestions.take(12))
            {'name': name, 'translated_name': '主题'},
        ],
      };
    }
    if (path.contains('trending-tags'))
      return {
        'trend_tags': [
          for (var i = 0; i < themes.length; i++)
            {
              'tag': themes[i],
              'translated_name': '主题',
              'illust': work(ids[i % ids.length]),
              'novel': work(ids[i % ids.length], novel: true),
            },
        ],
      };
    if (path.contains('/bookmark/add') || path.contains('/bookmark/delete')) {
      if (path.endsWith('/add')) {
        saved.add(id);
      } else {
        saved.remove(id);
      }
      return {};
    }
    if (path.contains('/follow/add') || path.contains('/follow/delete')) {
      if (path.endsWith('/add')) {
        following.add(uid);
      } else {
        following.remove(uid);
      }
      return {};
    }
    if (path.contains('/comment')) {
      final entries = comments.putIfAbsent(
        '$novel/$id',
        () => [
          for (final (index, text) in const [
            '很喜欢这里的光线。',
            '这个角度拍得真好。',
            '路过这里的时候也看到过这样的景色。',
            '配色看起来很舒服。',
          ].indexed)
            {
              'id': index + 1,
              'comment': text,
              'user': user(index + 2),
              'date': date,
              'has_replies': false,
            },
        ],
      );
      if (path.endsWith('/add'))
        entries.insert(0, {
          'id': entries.length + 1,
          'comment': params['comment'],
          'user': user(1),
          'date': date,
          'has_replies': false,
        });
      return {
        'comments': entries,
        'comment': entries.first,
        'total_comments': entries.length,
        'next_url': null,
      };
    }
    if (path.endsWith('/user/detail'))
      return {
        'user': user(uid),
        'profile': {
          for (final name in [
            'follow_users',
            'mypixiv_users',
            'illusts',
            'manga',
            'novels',
            'illust_bookmarks_public',
            'illust_series',
            'novel_series',
          ])
            'total_$name': 9,
          'background_image_url': photo(uid, 1000, 360),
          'is_premium': false,
          'is_using_custom_profile_image': true,
        },
        'profile_publicity': {
          for (final k in [
            'gender',
            'region',
            'birth_day',
            'birth_year',
            'job',
          ])
            k: 'public',
          'pawoo': false,
        },
        'workspace': {
          for (final k in [
            'pc',
            'monitor',
            'tool',
            'scanner',
            'tablet',
            'mouse',
            'printer',
            'desktop',
            'music',
            'desk',
            'chair',
            'comment',
          ])
            k: '',
        },
      };
    if (path.endsWith('/illust/detail')) return {'illust': work(id)};
    if (path.endsWith('/novel/detail')) return {'novel': work(id, novel: true)};
    if (path.contains('/webview/')) {
      final i = number('id');
      final data = {
        'id': '$i',
        'title': title(i),
        'userId': '${author(i)}',
        'coverUrl': photo(i, 600, 800),
        'tags': ['日常'],
        'caption': '散步手记',
        'cdate': date,
        'rating': {'like': 8, 'bookmark': 3, 'view': 18},
        'text':
            '${title(i)}\n\n'
            '${const ['我们沿着小路来到湖边。风吹过树梢，远处的小船慢慢靠岸。', '雨停后，石板路映着窗边的灯。街角的花店正在收拾门口的木箱。', '潮水刚刚退去，礁石间留下几面小小的镜子。我们在堤岸坐了一会。', '山路拐了几个弯才看见村庄。炊烟从屋顶升起来，消失在晚霞里。'][i % 4]}\n\n'
            '回去前，我们在附近转了一圈，把这段路记进了随身的本子。',
      };
      return '<html><script>var data = {novel: ${jsonEncode(data)}};</script></html>';
    }
    if (path.contains('spotlight'))
      return {
        'spotlight_articles': [
          for (final i in ids.take(18))
            {
              'id': i,
              'title': title(i),
              'pure_title': title(i),
              'thumbnail': photo(i, 764, 400),
              'article_url': 'https://www.pixivision.net/zh/a/$i',
              'publish_date': date,
            },
        ],
        'next_url': null,
      };
    if (path.contains('bookmark-tags'))
      return {
        'bookmark_tags': [
          {'name': '日常', 'count': saved.length},
        ],
      };
    if (path.endsWith('bookmark/detail'))
      return {
        'bookmark_detail': {
          'is_bookmarked': saved.contains(id),
          'tags': [],
          'restrict': 'public',
        },
      };
    if (path.endsWith('/user') ||
        path.contains('user/recommended') ||
        path.contains('user/related') ||
        path.contains('user/following') ||
        path.contains('user/follower')) {
      return {
        'user_previews': [
          for (var i = 1; i <= names.length; i++)
            if (!path.endsWith('following') || following.contains(i))
              {
                'user': user(i),
                'illusts': [
                  for (final j in ids.where((j) => author(j) == i).take(3))
                    work(j),
                ],
                'novels': [
                  for (final j in ids.where((j) => author(j) == i).take(3))
                    work(j, novel: true),
                ],
                'is_muted': false,
              },
        ],
        'next_url': null,
      };
    }
    if (path.endsWith('/novel/series')) {
      final sid = number('series_id');
      return {
        'novel_series_detail': {
          'id': sid,
          'title': '四季手记',
          'caption': '沿途的风景',
          'is_original': true,
          'is_concluded': false,
          'content_count': 8,
          'total_character_count': 544,
          'user': user(sid),
          'display_text': '四季手记',
          'novel_ai_type': 1,
          'watchlist_added': watched.contains(sid),
        },
        'novel_series_first_novel': work(sid, novel: true),
        'novel_series_latest_novel': work(sid + 2, novel: true),
        'novels': [for (final i in ids.take(8)) work(i, novel: true)],
        'next_url': null,
      };
    }
    final query = params['word']?.toString().trim() ?? '';
    final lowerQuery = query.toLowerCase();
    bool matchesQuery(int i) {
      if (!path.contains('/search/') || lowerQuery.isEmpty) return true;
      final searchable = [
        title(i),
        subjects[i % subjects.length],
        themes[i % themes.length],
        themes[(i + 7) % themes.length],
      ];
      return searchable.any(
        (text) => text.toLowerCase().contains(lowerQuery),
      );
    }

    final items = ids.where(
      (i) =>
          matchesQuery(i) &&
          (!path.contains('/bookmarks/') || saved.contains(i)) &&
          (!path.contains('/user/illusts') && !path.contains('/user/novels') ||
              author(i) == uid),
    );
    // 排行榜按分类与历史日期稳定轮换，任何 mode/date 都返回非空列表。
    final mode = params['mode']?.toString() ?? '';
    final rankSeed = _stableSeed('$mode/${params['date'] ?? ''}');
    final rankedPool = mode.contains('ai')
        ? [
            ...ids.where((i) => i % 7 == 0 && i % 5 != 0),
            ...ids.where((i) => !(i % 7 == 0 && i % 5 != 0)),
          ]
        : ids;
    final rankedIds = [
      for (var i = 0; i < 12; i++)
        rankedPool[(rankSeed + i) % rankedPool.length],
    ];
    return {
      collection: [for (final i in items) work(i, novel: novel)],
      'ranking_illusts': novel ? [] : [for (final i in rankedIds) work(i)],
      'ranking_novels': novel
          ? [for (final i in rankedIds) work(i, novel: true)]
          : [],
      'contest_exists': false,
      'privacy_policy': {},
      'next_url': null,
    };
  }

  static int _stableSeed(String text) {
    var seed = 17;
    for (final unit in text.codeUnits) {
      seed = (seed * 31 + unit) & 0x1fffffff;
    }
    return seed;
  }
}
