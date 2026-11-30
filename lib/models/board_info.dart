import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:json_annotation/json_annotation.dart';

part 'board_info.g.dart';

@JsonSerializable()
class BoardInfo {
  BoardInfo({
    required this.title,
    required this.content,
    required this.startDate,
    required this.endDate,
  });

  String title;
  String content;
  String startDate;
  String? endDate;

  factory BoardInfo.fromJson(Map<String, dynamic> json) =>
      _$BoardInfoFromJson(json);
  Map<String, dynamic> toJson() => _$BoardInfoToJson(this);
  
  static bool boardDataLoaded = false;
  
  static List<BoardInfo> boardList = [];

  static Future<List<BoardInfo>> load() async {
    if (DemoMode.active) {
      return boardList = [BoardInfo(title: '演示公告', content: '本地演示画廊已就绪。', startDate: '2026-04-18', endDate: null)];
    }
    final request = await Dio().get(
        'https://raw.githubusercontent.com/Notsfsssf/pixez-flutter/refs/heads/master/.github/board/ios.json',
        options: Options(responseType: ResponseType.plain));
    final list = (jsonDecode(request.data) as List)
        .map((e) => BoardInfo.fromJson(e))
        .toList();
    boardList = list;
    return list;
  }
}
