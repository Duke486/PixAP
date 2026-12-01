import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart' as Apple;
import 'package:flutter/cupertino.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoListSection,
        CupertinoSwitch,
        showCupertinoModalPopup;
import 'package:material_ui/material_ui.dart';
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/component/glass_sheet.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_page.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/main.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/search/estimated_popularity.dart';
import 'package:pixez/utils/haptic_util.dart';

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

class ResultIllustList extends StatefulWidget {
  final String word;

  const ResultIllustList({Key? key, required this.word}) : super(key: key);

  @override
  _ResultIllustListState createState() => _ResultIllustListState();
}

class _ResultIllustListState extends State<ResultIllustList> {
  late ApiForceSource futureGet;
  late ScrollController _scrollController;
  late StreamSubscription<String> listen;

  static const List<String> search_target = [
    "partial_match_for_tags",
    "exact_match_for_tags",
    "title_and_caption",
  ];

  String searchTarget = search_target[0];
  String selectSort = "date_desc";
  int searchAIType = 0;
  UgoiraFilter ugoiraFilter = UgoiraFilter.all;
  int _starValue = 0;
  SearchDatePreset _datePreset = SearchDatePreset.none;
  DateTimeRange? _dateTimeRange;
  List<int> _bookmarkNumList = [];
  bool recordRememberCurrentSelection = false;
  bool inited = false;

  static const List<int> starNum = [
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

  @override
  void initState() {
    _scrollController = ScrollController();
    checkInit();
    super.initState();
    listen = topStore.topStream.listen((event) {
      if (event == "401" && _scrollController.hasClients) {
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
    if (oldWidget.word != widget.word) {
      setState(_changeQueryParams);
    }
  }

  Future<void> checkInit() async {
    const prefix = 'illust_search_result_';
    const searchAIKey = '${prefix}_search_ai_type';
    const searchTargetKey = '${prefix}_search_target';
    const searchSortKey = '${prefix}_search_sort';
    const ugoiraFilterKey = '${prefix}_ugoira_filter';
    const rememberKey = 'illust_search_result_record_remember_current_selection';
    recordRememberCurrentSelection = Prefer.getBool(rememberKey) ?? false;
    if (recordRememberCurrentSelection && mounted) {
      searchTarget = Prefer.getString(searchTargetKey) ?? search_target[0];
      selectSort = Prefer.getString(searchSortKey) ?? "date_desc";
      searchAIType = Prefer.getInt(searchAIKey) ?? 0;
      ugoiraFilter = UgoiraFilter
          .values[Prefer.getInt(ugoiraFilterKey) ?? UgoiraFilter.all.index];
    }
    if (mounted) {
      setState(() {
        _changeQueryParams();
        inited = true;
      });
    }
  }

  Future<void> record() async {
    const prefix = 'illust_search_result_';
    await Prefer.setString('${prefix}_search_target', searchTarget);
    await Prefer.setString('${prefix}_search_sort', selectSort);
    await Prefer.setInt('${prefix}_search_ai_type', searchAIType);
    await Prefer.setInt('${prefix}_ugoira_filter', ugoiraFilter.index);
  }

  @override
  void dispose() {
    listen.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  int get _activeFilterCount {
    var count = 0;
    if (selectSort != 'date_desc') count++;
    if (searchTarget != search_target[0]) count++;
    if (ugoiraFilter != UgoiraFilter.all) count++;
    if (searchAIType != 0) count++;
    if (_starValue > 0 || _bookmarkNumList.isNotEmpty) count++;
    if (_dateTimeRange != null) count++;
    return count;
  }

  String _sortShortLabel(BuildContext context) {
    final s = I18n.of(context);
    return switch (selectSort) {
      'date_asc' => s.date_asc,
      'popular_desc' => s.popular_desc,
      'popular_male_desc' => s.popular_male_desc,
      'popular_female_desc' => s.popular_female_desc,
      'estimated' => s.estimated_popularity,
      _ => s.date_desc,
    };
  }

  String _datePresetLabel(BuildContext context, SearchDatePreset preset) {
    final s = I18n.of(context);
    return switch (preset) {
      SearchDatePreset.none => s.date_preset_none,
      SearchDatePreset.day1 => s.date_preset_1day,
      SearchDatePreset.week1 => s.date_preset_1week,
      SearchDatePreset.month1 => s.date_preset_1month,
      SearchDatePreset.month6 => s.date_preset_6months,
      SearchDatePreset.year1 => s.date_preset_1year,
      SearchDatePreset.custom => s.date_preset_custom,
    };
  }

  void _applyDatePreset(SearchDatePreset preset) {
    if (preset == SearchDatePreset.custom) {
      _pickCustomDateRange();
      return;
    }
    final now = DateTime.now();
    setState(() {
      _datePreset = preset;
      _dateTimeRange = switch (preset) {
        SearchDatePreset.none => null,
        SearchDatePreset.day1 =>
          DateTimeRange(start: now.subtract(const Duration(days: 1)), end: now),
        SearchDatePreset.week1 =>
          DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
        SearchDatePreset.month1 =>
          DateTimeRange(start: now.subtract(const Duration(days: 30)), end: now),
        SearchDatePreset.month6 =>
          DateTimeRange(start: now.subtract(const Duration(days: 180)), end: now),
        SearchDatePreset.year1 =>
          DateTimeRange(start: now.subtract(const Duration(days: 365)), end: now),
        SearchDatePreset.custom => _dateTimeRange,
      };
      _changeQueryParams();
    });
  }

  Future<void> _pickCustomDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: _dateTimeRange,
      firstDate: DateTime(2007, 8),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) {
      setState(() {
        _datePreset = SearchDatePreset.custom;
        _dateTimeRange = picked;
        _changeQueryParams();
      });
    }
  }

  void _changeQueryParams() {
    final word =
        _starValue == 0 ? widget.word : '${widget.word} ${_starValue}users入り';
    final target = searchTarget;
    final dates = _dateTimeRange;
    final ai = searchAIType;
    final bookmarkRange = List.of(_bookmarkNumList);
    final estimated = selectSort == 'estimated';
    final order = estimated ? 'date_desc' : selectSort;
    Future<Response> fetch(bool force) => apiClient.getSearchIllust(
          word,
          search_target: target,
          sort: order,
          start_date: dates?.start,
          end_date: dates?.end,
          bookmark_num: bookmarkRange,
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

  void _resetAllFilters() {
    HapticUtil.light();
    setState(() {
      searchTarget = search_target[0];
      selectSort = 'date_desc';
      searchAIType = 0;
      ugoiraFilter = UgoiraFilter.all;
      _starValue = 0;
      _bookmarkNumList = [];
      _datePreset = SearchDatePreset.none;
      _dateTimeRange = null;
      _changeQueryParams();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = I18n.of(context);
    final activeCount = _activeFilterCount;
    final starActive = _starValue > 0;
    final dateActive = _dateTimeRange != null;
    final sortActive = selectSort != 'date_desc';

    return Column(
      children: [
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            children: [
              _FilterChipPill(
                icon: Apple.CupertinoIcons.slider_horizontal_3,
                label: activeCount > 0 ? '筛选 · $activeCount' : '筛选',
                active: activeCount > 0,
                prominent: true,
                onTap: () => _openFilterSheet(context),
              ),
              const SizedBox(width: 8),
              _FilterChipPill(
                icon: Apple.CupertinoIcons.arrow_up_arrow_down,
                label: _sortShortLabel(context),
                active: sortActive,
                showChevron: true,
                onTap: () => _showQuickSortSheet(context),
              ),
              const SizedBox(width: 8),
              _FilterChipPill(
                icon: Apple.CupertinoIcons.heart,
                label: starActive ? '$_starValue+' : s.bookmark_count,
                active: starActive,
                showChevron: true,
                onTap: () => _showQuickStarSheet(context),
              ),
              const SizedBox(width: 8),
              _FilterChipPill(
                icon: Apple.CupertinoIcons.calendar,
                label: dateActive
                    ? _datePresetLabel(context, _datePreset)
                    : s.date_duration,
                active: dateActive,
                showChevron: true,
                onTap: () => _showQuickDateSheet(context),
              ),
              if (activeCount > 0) ...[
                const SizedBox(width: 8),
                _FilterChipPill(
                  icon: Apple.CupertinoIcons.refresh,
                  label: s.default_title,
                  active: false,
                  onTap: _resetAllFilters,
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: !inited
              ? const SizedBox.shrink()
              : LightingList(
                  key: ObjectKey(futureGet),
                  source: futureGet,
                  scrollController: _scrollController,
                  filter: (illust) {
                    return switch (ugoiraFilter) {
                      UgoiraFilter.all => true,
                      UgoiraFilter.onlyUgoira => illust.type == 'ugoira',
                      UgoiraFilter.noUgoira => illust.type != 'ugoira',
                    };
                  },
                ),
        ),
      ],
    );
  }

  void _showQuickSortSheet(BuildContext context) {
    HapticUtil.selectionClick();
    final s = I18n.of(context);
    final isPremium = accountStore.now?.isPremium == 1;
    final options = <(String, String)>[
      ('date_desc', s.date_desc),
      ('date_asc', s.date_asc),
      ('estimated', s.estimated_popularity),
      ('popular_desc', s.popular_desc),
      if (isPremium) ('popular_male_desc', s.popular_male_desc),
      if (isPremium) ('popular_female_desc', s.popular_female_desc),
    ];
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => CupertinoActionSheet(
        title: Text(s.sort_order),
        actions: [
          for (final (key, label) in options)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(sheetCtx);
                if (key == 'popular_desc' && !isPremium) {
                  setState(() {
                    futureGet = ApiForceSource(
                      futureGet: (_) => apiClient.getPopularPreview(widget.word),
                    );
                  });
                  return;
                }
                setState(() {
                  selectSort = key;
                  _changeQueryParams();
                });
              },
              child: Text(
                selectSort == key ? '✓  $label' : label,
                style: TextStyle(
                  fontWeight:
                      selectSort == key ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(sheetCtx),
          child: Text(s.cancel),
        ),
      ),
    );
  }

  void _showQuickStarSheet(BuildContext context) {
    HapticUtil.selectionClick();
    final s = I18n.of(context);
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => CupertinoActionSheet(
        title: Text(s.bookmark_count),
        actions: [
          for (final value in starNum)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(sheetCtx);
                setState(() {
                  _starValue = value;
                  _changeQueryParams();
                });
              },
              child: Text(
                (_starValue == value ? '✓  ' : '') +
                    (value == 0 ? s.default_title : '$value users入り'),
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(sheetCtx),
          child: Text(s.cancel),
        ),
      ),
    );
  }

  void _showQuickDateSheet(BuildContext context) {
    HapticUtil.selectionClick();
    final s = I18n.of(context);
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => CupertinoActionSheet(
        title: Text(s.date_duration),
        actions: [
          for (final preset in SearchDatePreset.values)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(sheetCtx);
                _applyDatePreset(preset);
              },
              child: Text(
                (_datePreset == preset &&
                            (preset != SearchDatePreset.none ||
                                _dateTimeRange == null)
                        ? '✓  '
                        : '') +
                    _datePresetLabel(context, preset),
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(sheetCtx),
          child: Text(s.cancel),
        ),
      ),
    );
  }

  void _openFilterSheet(BuildContext context) {
    HapticUtil.selectionClick();
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => ResultIllustSortWidget(
        searchAIType: searchAIType,
        selectSort: selectSort,
        searchTarget: searchTarget,
        ugoiraFilter: ugoiraFilter,
        starValue: _starValue,
        datePreset: _datePreset,
        onPremium: () {
          setState(() {
            futureGet = ApiForceSource(
              futureGet: (_) => apiClient.getPopularPreview(widget.word),
            );
          });
        },
        onApply: () {
          setState(_changeQueryParams);
        },
        onSateChange: ({
          required bool recordRememberCurrentSelection,
          required int searchAIType,
          required String searchTarget,
          required String selectSort,
          required UgoiraFilter ugoiraFilter,
          int? starValue,
          SearchDatePreset? datePreset,
        }) {
          final now = DateTime.now();
          setState(() {
            this.searchAIType = searchAIType;
            this.searchTarget = searchTarget;
            this.selectSort = selectSort;
            this.ugoiraFilter = ugoiraFilter;
            this.recordRememberCurrentSelection = recordRememberCurrentSelection;
            if (starValue != null) _starValue = starValue;
            if (datePreset != null && datePreset != SearchDatePreset.custom) {
              _datePreset = datePreset;
              _dateTimeRange = switch (datePreset) {
                SearchDatePreset.none => null,
                SearchDatePreset.day1 => DateTimeRange(
                    start: now.subtract(const Duration(days: 1)), end: now),
                SearchDatePreset.week1 => DateTimeRange(
                    start: now.subtract(const Duration(days: 7)), end: now),
                SearchDatePreset.month1 => DateTimeRange(
                    start: now.subtract(const Duration(days: 30)), end: now),
                SearchDatePreset.month6 => DateTimeRange(
                    start: now.subtract(const Duration(days: 180)), end: now),
                SearchDatePreset.year1 => DateTimeRange(
                    start: now.subtract(const Duration(days: 365)), end: now),
                SearchDatePreset.custom => _dateTimeRange,
              };
            }
          });
          if (recordRememberCurrentSelection) {
            record();
          }
          if (datePreset == SearchDatePreset.custom) {
            _pickCustomDateRange();
          }
        },
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final bool prominent;
  final bool showChevron;
  final VoidCallback onTap;

  const _FilterChipPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.prominent = false,
    this.showChevron = false,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final cardBg =
        Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    final labelColor =
        active ? (prominent ? Colors.white : primary) : Apple.CupertinoColors.label.resolveFrom(context);
    final bgColor = active
        ? (prominent ? primary : primary.withValues(alpha: 0.14))
        : cardBg;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(17),
          border: Border.all(
            color: active
                ? primary.withValues(alpha: prominent ? 0.0 : 0.35)
                : Apple.CupertinoColors.separator
                    .resolveFrom(context)
                    .withValues(alpha: 0.35),
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: labelColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: labelColor,
              ),
            ),
            if (showChevron) ...[
              const SizedBox(width: 3),
              Icon(
                Apple.CupertinoIcons.chevron_down,
                size: 11,
                color: labelColor.withValues(alpha: 0.75),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class ResultIllustSortWidget extends StatefulWidget {
  final int searchAIType;
  final String selectSort;
  final String searchTarget;
  final UgoiraFilter ugoiraFilter;
  final int starValue;
  final SearchDatePreset datePreset;
  final Function onPremium;
  final Function onApply;
  final Function({
    required String searchTarget,
    required String selectSort,
    required int searchAIType,
    required UgoiraFilter ugoiraFilter,
    required bool recordRememberCurrentSelection,
    int? starValue,
    SearchDatePreset? datePreset,
  }) onSateChange;

  const ResultIllustSortWidget({
    super.key,
    required this.searchAIType,
    required this.selectSort,
    required this.searchTarget,
    required this.ugoiraFilter,
    this.starValue = 0,
    this.datePreset = SearchDatePreset.none,
    required this.onPremium,
    required this.onApply,
    required this.onSateChange,
  });

  @override
  State<ResultIllustSortWidget> createState() => _ResultIllustSortWidgetState();
}

class _ResultIllustSortWidgetState extends State<ResultIllustSortWidget> {
  late int searchAIType = widget.searchAIType;
  late String selectSort = widget.selectSort;
  late String searchTarget = widget.searchTarget;
  late UgoiraFilter ugoiraFilter = widget.ugoiraFilter;
  late int starValue = widget.starValue;
  late SearchDatePreset datePreset = widget.datePreset;
  bool recordRememberCurrentSelection = false;

  static const List<String> search_target = [
    "partial_match_for_tags",
    "exact_match_for_tags",
    "title_and_caption",
  ];

  static const List<int> quickStars = [0, 100, 500, 1000, 5000, 10000, 30000, 50000];
  final rememberKey = 'illust_search_result_record_remember_current_selection';

  @override
  void initState() {
    super.initState();
    recordRememberCurrentSelection = Prefer.getBool(rememberKey) ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final s = I18n.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final cardBg =
        Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    final secondaryText =
        Apple.CupertinoColors.secondaryLabel.resolveFrom(context);
    final isPremium = accountStore.now?.isPremium == 1;

    final sortEntries = <(String, String, bool)>[
      ('date_desc', s.date_desc, false),
      ('date_asc', s.date_asc, false),
      ('estimated', s.estimated_popularity, false),
      ('popular_desc', s.popular_desc, !isPremium),
      if (isPremium) ('popular_male_desc', s.popular_male_desc, false),
      if (isPremium) ('popular_female_desc', s.popular_female_desc, false),
    ];

    final targetEntries = <(String, String)>[
      (search_target[0], s.partial_match_for_tag),
      (search_target[1], s.exact_match_for_tag),
      (search_target[2], s.title_and_caption),
    ];

    final ugoiraLabels = [s.all, s.ugoira_only, s.ugoira_none];
    final ugoiraIndex = UgoiraFilter.values.indexOf(ugoiraFilter);

    final datePresets = <(SearchDatePreset, String)>[
      (SearchDatePreset.none, s.date_preset_none),
      (SearchDatePreset.day1, s.date_preset_1day),
      (SearchDatePreset.week1, s.date_preset_1week),
      (SearchDatePreset.month1, s.date_preset_1month),
      (SearchDatePreset.month6, s.date_preset_6months),
      (SearchDatePreset.year1, s.date_preset_1year),
      (SearchDatePreset.custom, s.date_preset_custom),
    ];

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.84,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(
                children: [
                  Apple.CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(44, 34),
                    onPressed: () {
                      HapticUtil.light();
                      setState(() {
                        searchTarget = search_target.first;
                        selectSort = 'date_desc';
                        searchAIType = 0;
                        ugoiraFilter = UgoiraFilter.all;
                        starValue = 0;
                        datePreset = SearchDatePreset.none;
                      });
                    },
                    child: Text(
                      s.default_title,
                      style: TextStyle(fontSize: 15, color: secondaryText),
                    ),
                  ),
                  const Expanded(
                    child: Text(
                      '筛选与排序',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Apple.CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    minimumSize: const Size(44, 34),
                    color: primary,
                    borderRadius: BorderRadius.circular(18),
                    onPressed: () {
                      HapticUtil.selectionClick();
                      Prefer.setBool(rememberKey, recordRememberCurrentSelection);
                      widget.onSateChange(
                        searchTarget: searchTarget,
                        selectSort: selectSort,
                        searchAIType: searchAIType,
                        ugoiraFilter: ugoiraFilter,
                        recordRememberCurrentSelection:
                            recordRememberCurrentSelection,
                        starValue: starValue,
                        datePreset: datePreset,
                      );
                      widget.onApply();
                      Navigator.of(context).pop();
                    },
                    child: Text(
                      s.apply,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CupertinoListSection.insetGrouped(
                      backgroundColor: Colors.transparent,
                      margin: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 12),
                      header: Text(s.sort_order),
                      children: [
                        for (final (key, label, previewOnly) in sortEntries)
                          Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              dense: true,
                              tileColor: cardBg,
                              title: Row(
                                children: [
                                  Flexible(child: Text(label)),
                                  if (previewOnly) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: primary.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '预览',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              trailing: selectSort == key
                                  ? Icon(
                                      Apple.CupertinoIcons.check_mark,
                                      color: primary,
                                      size: 18,
                                    )
                                  : null,
                              onTap: () {
                                HapticUtil.selectionClick();
                                if (previewOnly) {
                                  NativeFeedback.showText(text: '热门预览');
                                  widget.onPremium();
                                  Navigator.of(context).pop();
                                  return;
                                }
                                setState(() => selectSort = key);
                              },
                            ),
                          ),
                      ],
                    ),
                    CupertinoListSection.insetGrouped(
                      backgroundColor: Colors.transparent,
                      margin: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
                      header: const Text('匹配范围'),
                      children: [
                        for (final (key, label) in targetEntries)
                          Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              dense: true,
                              tileColor: cardBg,
                              title: Text(label),
                              trailing: searchTarget == key
                                  ? Icon(
                                      Apple.CupertinoIcons.check_mark,
                                      color: primary,
                                      size: 18,
                                    )
                                  : null,
                              onTap: () {
                                HapticUtil.selectionClick();
                                setState(() => searchTarget = key);
                              },
                            ),
                          ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
                      child: Text(
                        '动图筛选',
                        style: TextStyle(fontSize: 13, color: secondaryText),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: GlassSegmentPicker(
                        compact: true,
                        maxWidth: 600,
                        labels: ugoiraLabels,
                        index: ugoiraIndex,
                        onSelect: (idx) {
                          HapticUtil.selectionClick();
                          setState(() => ugoiraFilter = UgoiraFilter.values[idx]);
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                      child: Text(
                        s.bookmark_count,
                        style: TextStyle(fontSize: 13, color: secondaryText),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final val in quickStars)
                            _SheetOptionPill(
                              label: val == 0 ? '不限' : '$val+',
                              selected: starValue == val,
                              onTap: () {
                                HapticUtil.selectionClick();
                                setState(() => starValue = val);
                              },
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                      child: Text(
                        s.date_duration,
                        style: TextStyle(fontSize: 13, color: secondaryText),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (preset, label) in datePresets)
                            _SheetOptionPill(
                              label: label,
                              selected: datePreset == preset,
                              onTap: () {
                                HapticUtil.selectionClick();
                                setState(() => datePreset = preset);
                              },
                            ),
                        ],
                      ),
                    ),
                    CupertinoListSection.insetGrouped(
                      backgroundColor: Colors.transparent,
                      margin: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                      children: [
                        Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            tileColor: cardBg,
                            title: Text(s.ai_generated),
                            trailing: CupertinoSwitch(
                              value: searchAIType != 1,
                              onChanged: (v) {
                                HapticUtil.light();
                                setState(() => searchAIType = !v ? 1 : 0);
                              },
                            ),
                          ),
                        ),
                        Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            tileColor: cardBg,
                            title: Text(s.remember_current_selections),
                            trailing: CupertinoSwitch(
                              value: recordRememberCurrentSelection,
                              onChanged: (v) {
                                HapticUtil.light();
                                setState(
                                    () => recordRememberCurrentSelection = v);
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetOptionPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SheetOptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final cardBg =
        Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? primary : cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? primary
                : Apple.CupertinoColors.separator
                    .resolveFrom(context)
                    .withValues(alpha: 0.35),
            width: 0.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? Colors.white
                : Apple.CupertinoColors.label.resolveFrom(context),
          ),
        ),
      ),
    );
  }
}
