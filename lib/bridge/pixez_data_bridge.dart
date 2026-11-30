import 'package:flutter/services.dart';

abstract final class PixezDataBridge {
  static const _device = MethodChannel('pixez/device');
  static const _gif = MethodChannel('samples.flutter.dev/battery');

  static Future<bool> isPhone() async =>
      await _device.invokeMethod<bool>('isPhone') == true;

  static Future<String?> encodeGif({
    required String directory,
    required List<int> delays,
    required String savedMessage,
  }) => _gif.invokeMethod<String>('getBatteryLevel', {
    'path': directory,
    'delay': delays.first,
    'delay_array': delays,
    'savedMessage': savedMessage,
  });
}
