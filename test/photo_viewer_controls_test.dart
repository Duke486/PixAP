import 'package:flutter/cupertino.dart' as Apple;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/image_cache_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/network/demo_catalog.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

class _Cache extends Fake implements DioCacheManager {
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;
}

void main() {
  testWidgets(
    'multi-image viewer controls stay at the bottom and a downward pull returns',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      pixivCacheManager = _Cache();
      addTearDown(() {
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      final work = Illusts.fromJson(DemoCatalog.instance.work(1));
      final pages = List.generate(
        2,
        (i) => MetaPages(
          imageUrls: MetaPagesImageUrls(
            squareMedium: 'https://example.invalid/$i',
            medium: 'https://example.invalid/$i',
            large: 'https://example.invalid/$i',
            original: 'https://example.invalid/$i',
          ),
        ),
      );
      work
        ..pageCount = 2
        ..metaPages = pages;
      // Supply a synthetic image frame directly to the in-memory provider.
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(90, 160);
      for (final page in pages) {
        final key = await PixivProvider.url(
          page.imageUrls!.large,
        ).obtainKey(ImageConfiguration.empty);
        PaintingBinding.instance.imageCache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: image.clone())),
          ),
        );
      }
      image.dispose();
      picture.dispose();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Navigator.of(ctx).push(
                Apple.CupertinoPageRoute(
                  builder: (_) => PhotoZoomPage(
                    index: 0,
                    illusts: work,
                    illustStore: IllustStore(work.id, work),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      for (final control in [find.text('1/2'), find.byIcon(Apple.CupertinoIcons.fullscreen)]) {
        expect(tester.getCenter(control).dy, greaterThan(790));
      }
      final route = ModalRoute.of(tester.element(find.byType(PhotoZoomPage)))!;
      final fingers = [await tester.startGesture(const Offset(160,390),pointer:2),
        await tester.startGesture(const Offset(230,390),pointer:3)];
      await fingers[0].moveTo(const Offset(75,390));
      await fingers[1].moveTo(const Offset(315,390));
      await tester.pump();
      await fingers[0].up();
      await fingers[1].up();
      await tester.pumpAndSettle();
      final imageBounds = tester.getRect(find.byType(RawImage).first);
      expect(imageBounds.top,lessThan(-30));
      final pan = await tester.startGesture(const Offset(190,300));
      await pan.moveBy(const Offset(0,50));
      await tester.pump();
      expect(route.animation!.value,1);
      await pan.up();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(PhotoZoomPage))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final freshRoute = ModalRoute.of(tester.element(find.byType(PhotoZoomPage)))!;
      final edgeSwipe = await tester.startGesture(const Offset(3, 220));
      await edgeSwipe.moveBy(const Offset(60, 0));
      await tester.pump();
      await edgeSwipe.moveBy(const Offset(240, 0));
      await tester.pump();
      expect(freshRoute.animation!.value, inExclusiveRange(0, 1));
      await edgeSwipe.up();
      await tester.pumpAndSettle();
      expect(find.byType(PhotoZoomPage), findsNothing);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
