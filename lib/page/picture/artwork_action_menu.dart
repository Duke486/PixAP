import 'package:pixez/bridge/native_feedback.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/glass_form_control.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/ban_illust_id.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/report/report_items_page.dart';
import 'package:share_plus/share_plus.dart';

enum _Action { pages, copy, share, link, block, report }

class ArtworkActionMenu extends StatelessWidget {
  const ArtworkActionMenu({
    super.key,
    required this.artwork,
    required this.selectPages,
  });
  final Illusts artwork;
  final VoidCallback selectPages;

  @override
  Widget build(BuildContext context) {
    final strings = I18n.of(context);
    final actions = [
      if (artwork.metaPages.isNotEmpty)
        (_Action.pages, strings.muti_choice_save, 'square.and.arrow.down'),
      (_Action.copy, strings.copymessage, 'doc.on.doc'),
      (_Action.share, strings.share, 'square.and.arrow.up'),
      (_Action.link, strings.link, 'link'),
      (_Action.block, strings.ban, 'nosign'),
      (_Action.report, strings.report, 'flag'),
    ];
    Future<void> choose(_Action action) async {
      final url = Uri.https('www.pixiv.net', '/artworks/${artwork.id}');
      switch (action) {
        case _Action.pages:
          selectPages();
        case _Action.copy:
        case _Action.link:
          final value = action == _Action.copy
              ? userSetting.illustToShareInfoText(artwork)
              : url.toString();
          await Clipboard.setData(ClipboardData(text: value));
          NativeFeedback.showText(text: strings.copied_to_clipboard);
        case _Action.share:
          final button = context.findRenderObject() as RenderBox;
          await SharePlus.instance.share(
            ShareParams(
              text: url.toString(),
              sharePositionOrigin:
                  button.localToGlobal(Offset.zero) & button.size,
            ),
          );
        case _Action.block:
          await muteStore.insertBanIllusts(
            BanIllustIdPersist(
              illustId: artwork.id.toString(),
              name: artwork.title,
            ),
          );
        case _Action.report:
          await Reporter.show(context, url);
      }
    }

    if (usesNativeFormControls) {
      return SizedBox.square(
        dimension: 44,
        child: GlassFormControl('menu', {
          'label': strings.more,
          'symbol': 'ellipsis',
          'fixedOrder': true,
          'labels': [for (final item in actions) item.$2],
          'symbols': [for (final item in actions) item.$3],
          'destructiveFrom': actions.length - 2,
          'dark': Theme.of(context).brightness == Brightness.dark,
        }, (index) => choose(actions[index as int].$1)),
      );
    }
    return PopupMenuButton<_Action>(
      tooltip: strings.more,
      onSelected: choose,
      itemBuilder: (_) => [
        for (final item in actions)
          PopupMenuItem(value: item.$1, child: Text(item.$2)),
      ],
    );
  }
}
