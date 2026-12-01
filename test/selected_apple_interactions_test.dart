import 'package:flutter/cupertino.dart' as Apple;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/page/picture/artwork_scroll_cover.dart';
import 'package:pixez/component/ugoira_painter.dart';
import 'package:pixez/models/ugoira_metadata_response.dart';
import 'package:pixez/page/soup/article_reader.dart';

void main() {
  testWidgets(
    'scrolling moves the cover slower than its details and leaves buttons tappable',
    (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              controller: scroll,
              paintOrder: SliverPaintOrder.lastIsTop,
              slivers: [
                SliverToBoxAdapter(
                  child: ArtworkScrollCover(
                    controller: scroll,
                    child: SizedBox(
                      height: 400,
                      child: GestureDetector(
                        key: const ValueKey('picture'),
                        onTap: () => tapped = true,
                        child: const ColoredBox(color: Colors.blue),
                      ),
                    ),
                  ),
                ),
                const SliverToBoxAdapter(
                  child: SizedBox(key: ValueKey('info'), height: 900),
                ),
              ],
            ),
          ),
        ),
      );
      final picture = find.byKey(const ValueKey('picture'));
      final info = find.byKey(const ValueKey('info'));
      expect(tester.getBottomLeft(picture).dy, tester.getTopLeft(info).dy);
      scroll.jumpTo(120);
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('info'))).dy, 280);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('picture'))).dy,
        closeTo(-120, .1),
      );
      scroll.jumpTo(220);
      await tester.pump();
      expect(tester.getTopLeft(picture).dy, closeTo(-203.8, .1));
      await tester.tapAt(const Offset(140, 90));
      expect(tapped, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'a wide article keeps its introduction full-width and pairs works in source order',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArticleReader(
              adaptiveColumns: true,
              toolbar: const SizedBox.shrink(),
              cover: const SizedBox.shrink(),
              itemCount: 4,
              itemBuilder: (_, i) =>
                  SizedBox(key: ValueKey(i), height: 80, child: Text('$i')),
            ),
          ),
        ),
      );
      Rect rect(int i) => tester.getRect(find.byKey(ValueKey(i)));
      expect(rect(0).width, rect(1).width * 2);
      expect(rect(1).top, rect(2).top);
      expect(rect(1).left, lessThan(rect(2).left));
      expect(rect(3).top, rect(1).bottom);
    },
  );

  testWidgets(
    'the artwork hero honors reduced motion and keeps the card interactive',
    (tester) async {
      var taps = 0;
      for (final reduce in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduce),
              child: NullHero(
                tag: 'cover',
                child: GestureDetector(
                  onTap: () => taps++,
                  child: const Text('Cover'),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(Hero), reduce ? findsNothing : findsOneWidget);
        await tester.tap(find.text('Cover'));
      }
      expect(taps, 2);
    },
  );

  testWidgets(
    'paused animation keeps the selected frame and speed across full screen',
    (tester) async {
      final frames = [
        for (int i = 0; i < 5; i++) Frame(file: '$i.png', delay: 80 + i * 20),
      ];
      final metadata = UgoiraMetadataResponse(
        ugoiraMetadata: UgoiraMetadata(
          frames: frames,
          zipUrls: ZipUrls(medium: ''),
        ),
      );
      final pool = [
        for (final frame in frames)
          File('/nonexistent-pixap-fixture/${frame.file}'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UgoiraWidget(
              size: const Size(300, 180),
              delay: 80,
              initialFrame: 2,
              initiallyPlaying: false,
              initialSpeed: 1.5,
              drawPools: pool,
              ugoiraMetadataResponse: metadata,
            ),
          ),
        ),
      );
      expect(find.text('3/5'), findsOneWidget);
      await tester.tap(find.byIcon(Apple.CupertinoIcons.fullscreen));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('3/5'), findsOneWidget);
      expect(find.text('1.5×'), findsOneWidget);
      tester.widget<Slider>(find.byType(Slider)).onChanged!(3);
      await tester.pump();
      await tester.tap(find.byIcon(Apple.CupertinoIcons.fullscreen_exit));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('4/5'), findsOneWidget);
      expect(find.byIcon(Apple.CupertinoIcons.play_fill), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
