import 'package:flutter/cupertino.dart';
import 'package:pixez/i18n.dart';

Future<bool> confirmAction(BuildContext context, {
  required String title, required String action, String? message,
  bool destructive = false,
}) async {
  final cancel = I18n.of(context).cancel;
  return await showCupertinoDialog<bool>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(context, false), child: Text(cancel)),
        CupertinoDialogAction(isDestructiveAction: destructive, isDefaultAction: !destructive,
          onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ),
  ) ?? false;
}
