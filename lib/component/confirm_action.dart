import 'dart:io';
import 'package:pixez/bridge/native_feedback.dart';
import 'package:flutter/cupertino.dart';
import 'package:pixez/i18n.dart';

Future<bool> confirmAction(BuildContext context, {
  required String title, required String action, String? message,
  bool destructive = false,
}) async {
  final cancel = I18n.of(context).cancel;
  if (Platform.isIOS) {
    return await NativeFeedback.channel.invokeMethod<bool>('confirm', {
      'title': title, 'action': action, 'message': message, 'cancel': cancel, 'destructive': destructive,
    }) ?? false;
  }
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
