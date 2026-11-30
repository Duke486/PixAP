import 'dart:io';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DemoMode {
  static const _channel = MethodChannel('pixez/demoSession');
  static bool active = false;
  static HttpServer? _images;
  static String image(int id) => 'http://127.0.0.1:${_images?.port ?? 0}/demo/$id.png';

  static Future<void> initialize() async {
    active = await _channel.invokeMethod<bool>('active') ?? false;
    if (!active) return;
    SharedPreferences.setPrefix('pixap.demo.');
    final preferences = await SharedPreferences.getInstance();
    if (!preferences.containsKey('demo_rank_seeded')) {
      if (!preferences.containsKey('mode_list')) {
        await preferences.setStringList('mode_list', ['day', 'day_male', 'day_female', 'week_original',
          'week_rookie', 'week', 'month', 'day_ai']);
      }
      await preferences.setBool('demo_rank_seeded', true);
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _images = server;
    server.listen((request) async {
      final match = RegExp(r'^/demo/(\d{1,2})\.png$').firstMatch(request.uri.path);
      final id = int.tryParse(match?.group(1) ?? '');
      try {
        if (request.method != 'GET' || id == null || id >= 36) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          final bytes = await rootBundle.load('assets/demo/landscape-$id.png');
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
        }
      } finally {
        await request.response.close();
      }
    });
  }

  static Future<void> restart(bool enabled) =>
      _channel.invokeMethod<void>('restart', enabled);
}
