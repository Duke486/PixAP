import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/component/ipad_surface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/page/hello/hello_page.dart' show IPadReadingPage;
import 'package:pixez/page/search/result/painter/search_result_painter_page.dart';
import 'package:pixez/page/search/result_illust_list.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class ResultPage extends StatefulWidget {
  final String word;
  final String translatedName;

  const ResultPage({Key? key, required this.word, this.translatedName = ''})
      : super(key: key);

  @override
  _ResultPageState createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  int index = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    tagHistoryStore.insert(
      TagsPersist(name: widget.word, translatedName: widget.translatedName),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _openQueryEditor(BuildContext context) {
    HapticUtil.selectionClick();
    Navigator.of(context).push(
      Apple.CupertinoPageRoute<void>(
        builder: (_) => SearchSuggestionPage(preword: widget.word),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groupedBg =
        Apple.CupertinoColors.systemGroupedBackground.resolveFrom(context);
    final pillFill =
        Apple.CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final secondaryText =
        Apple.CupertinoColors.secondaryLabel.resolveFrom(context);
    final s = I18n.of(context);

    return IPadReadingPage(
      child: Scaffold(
        backgroundColor: groupedBg,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: const Icon(Apple.CupertinoIcons.back, size: 22),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _openQueryEditor(context),
                        child: Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: pillFill,
                            borderRadius: BorderRadius.circular(19),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Apple.CupertinoIcons.search,
                                size: 16,
                                color: secondaryText,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  widget.word,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 124,
                      height: 38,
                      child: AnimatedBuilder(
                        animation: _tabController,
                        builder: (context, _) => GlassSegmentPicker(
                          compact: true,
                          maxWidth: 124,
                          labels: [s.illust, s.painter],
                          index: _tabController.index,
                          onSelect: (i) {
                            HapticUtil.selectionClick();
                            if (i == index) {
                              topStore.setTop("401");
                            }
                            index = i;
                            _tabController.animateTo(i);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    ResultIllustList(word: widget.word),
                    SearchResultPainterPage(word: widget.word),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
