import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_page.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/main.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/search/estimated_popularity.dart';

enum UgoiraFilter {
  all,
  onlyUgoira,
  noUgoira,
}

enum SearchDatePreset {
  none,
  day1,
  week1,
  month1,
  month6,
  year1,
  custom,
}

/// Shared filter state between `ResultPage` (which drives the native iOS 27
/// Liquid Glass header & filter chrome) and `ResultIllustList`.
class SearchFilterState extends ChangeNotifier {
  static const List<String> searchTargets = [
    'partial_match_for_tags',
    'exact_match_for_tags',
    'title_and_caption',
  ];

  static const List<int> starNumbers = [
    0,
    100,
    250,
    500,
    1000,
    5000,
    10000,
    20000,
    30000,
    50000,
    100000,
  ];

  static const _prefix = 'illust_search_result_';
  static const _rememberKey =
      'illust_search_result_record_remember_current_selection';

  String searchTarget = searchTargets[0];
  String selectSort = 'date_desc';
  int searchAIType = 0;
  UgoiraFilter ugoiraFilter = UgoiraFilter.all;
  int starValue = 0;
  SearchDatePreset datePreset = SearchDatePreset.none;
  DateTimeRange? dateTimeRange;
  bool rememberSelection = false;
  bool initialized = false;
  bool popularPreviewRequested = false;

  Future<void> loadSavedPreferences() async {
    rememberSelection = Prefer.getBool(_rememberKey) ?? false;
    if (rememberSelection) {
      searchTarget =
          Prefer.getString('${_prefix}_search_target') ?? searchTargets[0];
      selectSort = Prefer.getString('${_prefix}_search_sort') ?? 'date_desc';
      searchAIType = Prefer.getInt('${_prefix}_search_ai_type') ?? 0;
      final savedUgoira =
          Prefer.getInt('${_prefix}_ugoira_filter') ?? UgoiraFilter.all.index;
      ugoiraFilter = UgoiraFilter
          .values[savedUgoira.clamp(0, UgoiraFilter.values.length - 1)];
    }
    initialized = true;
    notifyListeners();
  }

  Future<void> _persistIfRemembered() async {
    await Prefer.setBool(_rememberKey, rememberSelection);
    if (!rememberSelection) return;
    await Prefer.setString('${_prefix}_search_target', searchTarget);
    await Prefer.setString('${_prefix}_search_sort', selectSort);
    await Prefer.setInt('${_prefix}_search_ai_type', searchAIType);
    await Prefer.setInt('${_prefix}_ugoira_filter', ugoiraFilter.index);
  }

  void applyNativeChanges(Map<Object?, Object?> raw) {
    popularPreviewRequested = false;
    if (raw['sort'] is String) {
      selectSort = raw['sort'] as String;
    }
    if (raw['searchTarget'] is String) {
      searchTarget = raw['searchTarget'] as String;
    }
    if (raw['ugoiraFilter'] is int) {
      final idx = (raw['ugoiraFilter'] as int)
          .clamp(0, UgoiraFilter.values.length - 1);
      ugoiraFilter = UgoiraFilter.values[idx];
    }
    if (raw['starValue'] is int) {
      starValue = raw['starValue'] as int;
    }
    if (raw['searchAIType'] is int) {
      searchAIType = raw['searchAIType'] as int;
    }
    if (raw['rememberSelection'] is bool) {
      rememberSelection = raw['rememberSelection'] as bool;
    }
    if (raw['datePreset'] is String) {
      final presetKey = raw['datePreset'] as String;
      final parsed = _parseDatePreset(presetKey);
      datePreset = parsed;
      final now = DateTime.now();
      if (parsed == SearchDatePreset.custom) {
        final startMs = raw['startDateMs'];
        final endMs = raw['endDateMs'];
        if (startMs is int && endMs is int) {
          final s = DateTime.fromMillisecondsSinceEpoch(startMs);
          final e = DateTime.fromMillisecondsSinceEpoch(endMs);
          dateTimeRange = DateTimeRange(
            start: s.isAfter(e) ? e : s,
            end: s.isAfter(e) ? s : e,
          );
        }
      } else {
        dateTimeRange = switch (parsed) {
          SearchDatePreset.none => null,
          SearchDatePreset.day1 =>
            DateTimeRange(start: now.subtract(const Duration(days: 1)), end: now),
          SearchDatePreset.week1 =>
            DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
          SearchDatePreset.month1 => DateTimeRange(
              start: now.subtract(const Duration(days: 30)), end: now),
          SearchDatePreset.month6 => DateTimeRange(
              start: now.subtract(const Duration(days: 180)), end: now),
          SearchDatePreset.year1 => DateTimeRange(
              start: now.subtract(const Duration(days: 365)), end: now),
          SearchDatePreset.custom => dateTimeRange,
        };
      }
    }
    _persistIfRemembered();
    notifyListeners();
  }

  void triggerPopularPreview() {
    popularPreviewRequested = true;
    NativeFeedback.showText(text: '热门预览');
    notifyListeners();
  }

  void resetAll() {
    popularPreviewRequested = false;
    searchTarget = searchTargets[0];
    selectSort = 'date_desc';
    searchAIType = 0;
    ugoiraFilter = UgoiraFilter.all;
    starValue = 0;
    datePreset = SearchDatePreset.none;
    dateTimeRange = null;
    _persistIfRemembered();
    notifyListeners();
  }

  static SearchDatePreset _parseDatePreset(String key) {
    return switch (key) {
      'day1' => SearchDatePreset.day1,
      'week1' => SearchDatePreset.week1,
      'month1' => SearchDatePreset.month1,
      'month6' => SearchDatePreset.month6,
      'year1' => SearchDatePreset.year1,
      'custom' => SearchDatePreset.custom,
      _ => SearchDatePreset.none,
    };
  }

  Map<String, Object?> toNativePayload({
    required BuildContext context,
    required int sessionId,
    required String word,
    required int tabIndex,
  }) {
    final s = I18n.of(context);
    final isPremium = accountStore.now?.isPremium == 1;
    final sortOptions = <Map<String, Object?>>[
      {'key': 'date_desc', 'label': s.date_desc, 'previewOnly': false},
      {'key': 'date_asc', 'label': s.date_asc, 'previewOnly': false},
      {'key': 'estimated', 'label': s.estimated_popularity, 'previewOnly': false},
      {'key': 'popular_desc', 'label': s.popular_desc, 'previewOnly': !isPremium},
      if (isPremium)
        {
          'key': 'popular_male_desc',
          'label': s.popular_male_desc,
          'previewOnly': false,
        },
      if (isPremium)
        {
          'key': 'popular_female_desc',
          'label': s.popular_female_desc,
          'previewOnly': false,
        },
    ];

    final targetOptions = <Map<String, Object?>>[
      {'key': searchTargets[0], 'label': s.partial_match_for_tag},
      {'key': searchTargets[1], 'label': s.exact_match_for_tag},
      {'key': searchTargets[2], 'label': s.title_and_caption},
    ];

    final starOptions = <Map<String, Object?>>[
      for (final value in starNumbers)
        {
          'value': value,
          'label': value == 0 ? s.default_title : '$value users入り',
        },
    ];

    final dateOptions = <Map<String, Object?>>[
      {'key': 'none', 'label': s.date_preset_none},
      {'key': 'day1', 'label': s.date_preset_1day},
      {'key': 'week1', 'label': s.date_preset_1week},
      {'key': 'month1', 'label': s.date_preset_1month},
      {'key': 'month6', 'label': s.date_preset_6months},
      {'key': 'year1', 'label': s.date_preset_1year},
      {'key': 'custom', 'label': s.date_preset_custom},
    ];

    return {
      'sessionId': sessionId,
      'word': word,
      'tabIndex': tabIndex,
      'tabLabels': [s.illust, s.painter],
      'isPremium': isPremium,
      'sort': selectSort,
      'searchTarget': searchTarget,
      'ugoiraFilter': ugoiraFilter.index,
      'starValue': starValue,
      'datePreset': datePreset.name,
      if (dateTimeRange != null)
        'startDateMs': dateTimeRange!.start.millisecondsSinceEpoch,
      if (dateTimeRange != null)
        'endDateMs': dateTimeRange!.end.millisecondsSinceEpoch,
      'searchAIType': searchAIType,
      'rememberSelection': rememberSelection,
      'sortOptions': sortOptions,
      'targetOptions': targetOptions,
      'ugoiraLabels': [s.all, s.ugoira_only, s.ugoira_none],
      'starOptions': starOptions,
      'dateOptions': dateOptions,
      'labels': {
        'filterTitle': '筛选',
        'filterSheetTitle': '筛选与排序',
        'sortSection': s.sort_order,
        'targetSection': '匹配范围',
        'ugoiraSection': '动图筛选',
        'bookmarkSection': s.bookmark_count,
        'dateSection': s.date_duration,
        'preferencesSection': '偏好设置',
        'aiToggle': s.ai_generated,
        'rememberToggle': s.remember_current_selections,
        'reset': s.default_title,
        'apply': s.apply,
        'cancel': s.cancel,
        'done': s.ok,
        'customDateTitle': s.date_preset_custom,
        'startDate': '开始日期',
        'endDate': '结束日期',
        'previewBadge': '预览',
      },
    };
  }
}

class ResultIllustList extends StatefulWidget {
  final String word;
  final SearchFilterState? filterState;
  final double topInset;

  const ResultIllustList({
    Key? key,
    required this.word,
    this.filterState,
    this.topInset = 0,
  }) : super(key: key);

  @override
  _ResultIllustListState createState() => _ResultIllustListState();
}

class _ResultIllustListState extends State<ResultIllustList> {
  late final SearchFilterState _ownedFilterState;
  SearchFilterState get _filters => widget.filterState ?? _ownedFilterState;

  late ApiForceSource futureGet;
  late ScrollController _scrollController;
  late StreamSubscription<String> listen;

  @override
  void initState() {
    super.initState();
    _ownedFilterState = SearchFilterState();
    _scrollController = ScrollController();
    _filters.addListener(_onFilterChanged);
    if (_filters.initialized) {
      _changeQueryParams();
    } else {
      _filters.loadSavedPreferences();
    }
    listen = topStore.topStream.listen((event) {
      if (event == '401' && _scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  void didUpdateWidget(ResultIllustList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filterState != widget.filterState) {
      (oldWidget.filterState ?? _ownedFilterState)
          .removeListener(_onFilterChanged);
      _filters.addListener(_onFilterChanged);
    }
    if (oldWidget.word != widget.word && _filters.initialized) {
      setState(_changeQueryParams);
    }
  }

  void _onFilterChanged() {
    if (!mounted) return;
    setState(_changeQueryParams);
  }

  @override
  void dispose() {
    _filters.removeListener(_onFilterChanged);
    _ownedFilterState.dispose();
    listen.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _changeQueryParams() {
    if (_filters.popularPreviewRequested) {
      futureGet = ApiForceSource(
        futureGet: (_) => apiClient.getPopularPreview(widget.word),
      );
      return;
    }
    final star = _filters.starValue;
    final word = star == 0 ? widget.word : '${widget.word} ${star}users入り';
    final target = _filters.searchTarget;
    final dates = _filters.dateTimeRange;
    final ai = _filters.searchAIType;
    final estimated = _filters.selectSort == 'estimated';
    final order = estimated ? 'date_desc' : _filters.selectSort;
    Future<Response> fetch(bool force) => apiClient.getSearchIllust(
          word,
          search_target: target,
          sort: order,
          start_date: dates?.start,
          end_date: dates?.end,
          bookmark_num: const <int>[],
          search_ai_type: ai,
          force: force,
        );
    if (estimated) {
      final search = EstimatedPopularity(
        fetchFirst: fetch,
        fetchNext: apiClient.getNext,
      );
      futureGet = ApiForceSource(
        futureGet: search.refresh,
        nextPage: search.page,
      );
    } else {
      futureGet = ApiForceSource(futureGet: fetch);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_filters.initialized) {
      return const SizedBox.shrink();
    }
    return LightingList(
      key: ObjectKey(futureGet),
      source: futureGet,
      topInset: Platform.isIOS ? widget.topInset : 0,
      scrollController: _scrollController,
      filter: (illust) {
        return switch (_filters.ugoiraFilter) {
          UgoiraFilter.all => true,
          UgoiraFilter.onlyUgoira => illust.type == 'ugoira',
          UgoiraFilter.noUgoira => illust.type != 'ugoira',
        };
      },
    );
  }
}
