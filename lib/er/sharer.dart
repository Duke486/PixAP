import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:pixez/bridge/native_apple_platform.dart';

class Sharer {
  static Future<void> exportUint8List(
      BuildContext context, Uint8List uint8List, String fileName) async {
    final tempDir = await getTemporaryDirectory();
    final file = File(p.join(tempDir.path, fileName));
    await file.writeAsBytes(uint8List);
    await NativeApplePlatform.shareFile(file.path);
  }
}
