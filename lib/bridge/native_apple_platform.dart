import 'package:flutter/services.dart';

/// Pure Apple-native platform facade backed by `NativeApplePlatformBridge.swift`
/// (`UIApplication.open`, `SFSafariViewController`, `UIActivityViewController`,
/// `UIDocumentPickerViewController`).
///
/// Replaces `url_launcher`, `share_plus`, `file_picker`, `image_picker`,
/// and `permission_handler`.
class NativeApplePlatform {
  static const MethodChannel _channel = MethodChannel('pixez/applePlatform');

  static Future<bool> openUrl(String url, {bool inApp = false}) async {
    try {
      final result = await _channel.invokeMethod<bool>('openUrl', {
        'url': url,
        'inApp': inApp,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareText(String text, {String? subject}) async {
    try {
      final result = await _channel.invokeMethod<bool>('share', {
        'text': text,
        if (subject != null && subject.isNotEmpty) 'subject': subject,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareFile(String filePath, {String? text}) async {
    try {
      final result = await _channel.invokeMethod<bool>('share', {
        'filePath': filePath,
        if (text != null && text.isNotEmpty) 'text': text,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List?> pickFileBytes({List<String>? extensions}) async {
    try {
      return await _channel.invokeMethod<Uint8List>('pickFile', {
        if (extensions != null && extensions.isNotEmpty) 'extensions': extensions,
      });
    } catch (_) {
      return null;
    }
  }
}
