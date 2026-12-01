import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/component/settings_navigation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/board_info.dart';
import 'package:url_launcher/url_launcher.dart';

class BoardPage extends StatefulWidget {
  final List<BoardInfo> boardList;
  const BoardPage({super.key, required this.boardList});

  @override
  State<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends State<BoardPage> {
  late List<BoardInfo> _boardList = widget.boardList;

  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    fetchBoard();
  }

  Future<void> fetchBoard({bool refresh = false}) async {
    try {
      if (!refresh && _boardList.isNotEmpty) {
        return;
      }
      if (!refresh && BoardInfo.boardDataLoaded) {
        setState(() {
          _boardList = BoardInfo.boardList;
        });
        return;
      }
      final list = await BoardInfo.load();
      BoardInfo.boardList = list;
      BoardInfo.boardDataLoaded = true;
      if (mounted) {
        setState(() {
          _boardList = list;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context),
        title: Text(I18n.of(context).bulletin_board),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() { _failed = false; _loading = true; });
          await fetchBoard(refresh: true);
        },
        backgroundColor: Theme.of(context).cardColor,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (_boardList.isEmpty)
              Padding(padding: const EdgeInsets.all(24), child: Center(child: _loading
                ? const Apple.CupertinoActivityIndicator()
                : _failed ? TextButton(onPressed: () { setState(() { _failed = false; _loading = true; }); fetchBoard(refresh: true); },
                    child: Text(I18n.of(context).loading_failed_retry_message))
                  : Text(I18n.of(context).empty_notice))),
            for (final board in _boardList)
              Container(
                margin: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(height: 1),
                    Text(
                      board.title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    SizedBox(
                      height: 1,
                    ),
                    HtmlWidget(
                      board.content,
                      onTapUrl: (url) {
                        return launchUrl(Uri.parse(url));
                      },
                    ),
                  ],
                ),
              )
          ],
        ),
      ),
    );
  }
}
