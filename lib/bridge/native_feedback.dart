import 'dart:io';
import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/services.dart';

class NativeFeedback {
  static const channel = MethodChannel('pixez/feedback');

  static Future<int?> showText({
    required String text,
    String kind = 'info',
    List<String> actions = const [],
  }) async {
    if (Platform.isIOS) {
      return channel.invokeMethod<int>('hud', {
        'text': text,
        'kind': kind,
        'actions': actions,
      });
    }
    BotToast.showText(text: text);
    return null;
  }

  static Future<void> showLoading() async {
    if (Platform.isIOS) {
      await channel.invokeMethod<void>('loading', true);
    } else {
      BotToast.showLoading();
    }
  }

  static Future<void> closeAllLoading() async {
    if (Platform.isIOS) {
      await channel.invokeMethod<void>('loading', false);
    } else {
      BotToast.closeAllLoading();
    }
  }

  static Future<int?> choose(String title, List<String> labels) =>
      channel.invokeMethod<int>('choose', {'title': title, 'labels': labels});
}
