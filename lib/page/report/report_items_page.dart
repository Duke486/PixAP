import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:pixez/component/confirm_action.dart';
import 'package:pixez/i18n.dart';
import 'package:url_launcher/url_launcher.dart';

class Reporter {
  static Future<void> show(BuildContext context, Uri target) async {
    final strings = I18n.of(context);
    final proceed = await confirmAction(context, title: strings.report,
      message: strings.report_on_pixiv_hint, action: strings.open_pixiv);
    if (!proceed || !context.mounted) return;
    bool opened;
    try {
      opened = await launchUrl(target, mode: LaunchMode.inAppBrowserView);
    } on PlatformException {
      opened = false;
    }
    if (!opened && context.mounted) {
      await showCupertinoDialog<void>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          content: Text(strings.loading_failed_retry_message),
          actions: [CupertinoDialogAction(onPressed: () => Navigator.pop(context), child: Text(strings.ok))],
        ),
      );
    }
  }
}
