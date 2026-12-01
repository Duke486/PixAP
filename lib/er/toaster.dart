import 'package:pixez/bridge/native_feedback.dart';

class Toaster {
  static Future<void> downloadOk(String text) async {
    await NativeFeedback.showText(text: text, kind: 'success');
  }

  static Future<void> showText(String text) async {
    await NativeFeedback.showText(text: text);
  }
}
