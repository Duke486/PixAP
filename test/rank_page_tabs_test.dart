import 'package:flutter/cupertino.dart' as Apple;
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/progressive_toolbar_blur.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/hello/ranking/rank_page.dart';
import 'package:pixez/page/hello/ranking/rank_store.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('all ranking tabs fit and remain tappable at narrow widths', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.reset();
      debugDefaultTargetPlatformOverride = null;
    });
    SharedPreferences.setMockInitialValues({
      'mode_list': RankStore().intialModeList,
    });
    await Prefer.init();
    // Leave requests pending so this test exercises only the toolbar.
    final network = _PendingDio();
    apiClient.httpClient = network;

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh', 'CN'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: RankPage()),
      ),
    );
    await tester.pump();

    final pages = find.byType(TabBarView);
    final controller = DefaultTabController.of(tester.element(pages));
    const labels = [
      '每日',
      '男性向',
      '女性向',
      '原创',
      '新人',
      '每周',
      '每月',
      'AI',
      '🆁18 AI',
      '🆁18',
      '🆁18 周榜',
      '🆁18 怪诞',
    ];
    expect(
      tester.getCenter(find.text('重选')).dx,
      lessThan(tester.getCenter(find.byIcon(Apple.CupertinoIcons.calendar)).dx),
    );
    for (final label in labels) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    final last = find.text(labels.last);
    await tester.drag(last, const Offset(-120, 0));
    await tester.pump();
    expect(controller.index, 0);
    await tester.tap(last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(controller.index, labels.length - 1);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final glass = find.byType(NativeGlassControl);
    const device = MethodChannel('pixez/device');
    for (final width in [320.0, 390.0, 650.0, 1100.0]) {
      messenger.setMockMethodCallHandler(device, (_) async => width < 600);
      await initializeAppleDevice();
      tester.view.physicalSize = Size(width, 800);
      await tester.pump();
      expect(find.byType(ProgressiveToolbarBlur), findsOneWidget);
      final rows = tester.widgetList<NativeGlassControl>(glass).toList();
      expect(rows.expand((row) => row.labels), orderedEquals(labels));
      expect(rows.last.index, rows.last.labels.length - 1);
      expect(rows.every((row) => row.prominent), isTrue);
      {
        expect(rows, hasLength(1));
        final strip = find.ancestor(of: glass, matching: find.byType(SingleChildScrollView));
        final position = tester.state<ScrollableState>(find.descendant(
          of: strip.first, matching: find.byType(Scrollable),
        ).first).position;
        final stripWidth = tester.getSize(strip.first).width;
        expect(stripWidth, lessThanOrEqualTo(width));
        final row = rows.single;
        for (final (i, label) in labels.indexed) {
          final text = TextPainter(textDirection: TextDirection.ltr,
            text: TextSpan(text: label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)))..layout();
          expect(row.segmentWidths![i], greaterThanOrEqualTo(text.width));
          text.dispose();
        }
        if (position.maxScrollExtent == 0) continue;
        position.jumpTo(0);
        await tester.pump();
        final startBlur = find.byKey(const ValueKey('rank-blur-start'));
        final endBlur = find.byKey(const ValueKey('rank-blur-end'));
        expect(startBlur, findsNothing);
        expect(endBlur, findsOneWidget);
        position.jumpTo(position.maxScrollExtent / 2);
        await tester.pump();
        expect(startBlur, findsOneWidget);
        expect(endBlur, findsOneWidget);
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        expect(endBlur, findsNothing);
        position.jumpTo(0);
        await tester.drag(strip.first, const Offset(-160, 0));
        await tester.pump(const Duration(milliseconds: 350));
        expect(position.pixels, greaterThan(0));
      }
    }
    messenger.setMockMethodCallHandler(device, null);
    tester.widgetList<NativeGlassControl>(glass).first.onSelect(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(controller.index, 0);

    const dates = MethodChannel('pixez/rankDatePicker');
    final requests = <MethodCall>[];
    List<int>? response;
    messenger.setMockMethodCallHandler(dates, (call) async {
      requests.add(call);
      return response;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(dates, null));
    await tester.tap(find.byIcon(Apple.CupertinoIcons.calendar));
    await tester.pump();
    expect(requests.single.method, 'pick');
    expect(requests.single.arguments['minimum'], [2007, 8, 1]);
    expect(network.dates.last, isNull);

    response = [2020, 2, 3];
    await tester.tap(find.byIcon(Apple.CupertinoIcons.calendar));
    await tester.pump();
    await tester.pump();
    expect(network.dates.last, '2020-02-03');
    expect(controller.index, 0);
    await tester.tap(find.text('重选'));
    await tester.pump(const Duration(milliseconds: 350));
    final save = find.widgetWithText(TextButton, '保存');
    expect(
      find.ancestor(of: save, matching: find.byType(IPadSurface)),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(save).dy,
      greaterThan(tester.getBottomLeft(find.byType(Wrap).last).dy),
    );
    for (final mode in ['day','day_male','day_female','week_original','week_rookie','week','month','day_ai','day_r18_ai','day_r18']) {
      await tester.tap(find.byKey(ValueKey(mode)));
    }
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(Prefer.getStringList('mode_list'), ['week_r18', 'week_r18g']);
    expect(
      tester.widgetList<NativeGlassControl>(glass).expand((row) => row.labels),
      ['🆁18 周榜', '🆁18 怪诞'],
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    debugDefaultTargetPlatformOverride = null;
  });
}

class _PendingDio extends DioForNative {
  final dates = <Object?>[];
  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) {
    dates.add(queryParameters?['date']);
    return Completer<Response<T>>().future;
  }
}
