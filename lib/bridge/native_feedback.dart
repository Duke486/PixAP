import 'package:flutter/services.dart';

class NativeFeedback {
  static const channel = MethodChannel('pixez/feedback');

  static Future<int?> showText({
    required String text,
    String kind = 'info',
    List<String> actions = const [],
  }) async {
    try {
      return await channel.invokeMethod<int>('hud', {
        'text': text,
        'kind': kind,
        'actions': actions,
      });
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> showLoading() async {
    try {
      await channel.invokeMethod<void>('loading', true);
    } on MissingPluginException {}
  }

  static Future<void> closeAllLoading() async {
    try {
      await channel.invokeMethod<void>('loading', false);
    } on MissingPluginException {}
  }

  static Future<int?> choose(String title, List<String> labels) =>
      channel.invokeMethod<int>('choose', {'title': title, 'labels': labels});
}
