import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/main.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/page/picture/artwork_edge_back.dart';

void main() {
  testWidgets('artwork corners interpolate while opening and during an interactive return', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const rounded = BorderRadius.vertical(top: Radius.circular(22));
    const tag = 'rounded-card';
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => Scaffold(body:
      GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => Navigator.of(ctx).push(
        ArtworkHeroRoute<void>(builder: (_) => const ArtworkEdgeBack(child: Center(child:
          NullHero(tag:tag,child:SizedBox.square(dimension:260)))))),
        child:const NullHero(tag:tag,radius:rounded,child:SizedBox.square(dimension:75)))))));
    double radius() => tester.widgetList<ClipRRect>(find.byType(ClipRRect))
      .map((clip) => clip.borderRadius.resolve(TextDirection.ltr).topLeft.x)
      .singleWhere((value) => value > 0 && value < 22);
    await tester.tapAt(const Offset(30,32));
    await tester.pump();
    await tester.pump(const Duration(milliseconds:60));
    final opening = radius();
    await tester.pump(const Duration(milliseconds:50));
    expect(radius(),lessThan(opening));
    await tester.pumpAndSettle();
    final pull = await tester.startGesture(const Offset(3,240));
    await pull.moveBy(const Offset(100,0));
    await tester.pump();
    await tester.pump();
    final returning = radius();
    await pull.moveBy(const Offset(160,0));
    await tester.pump();
    expect(radius(),greaterThan(returning));
    await pull.up();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets(
    'pulling down dismisses artwork only from the top of the touched scroll view',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Navigator.of(ctx).push(
                ArtworkHeroRoute<void>(
                  builder: (_) => ArtworkEdgeBack(
                    child: ListView(
                      controller: scroll,
                      children: const [SizedBox(height: 1800)],
                    ),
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
      final route = ModalRoute.of(tester.element(find.byType(ListView)))!;
      scroll.jumpTo(240);
      await tester.dragFrom(const Offset(280, 150), const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(route.isCurrent, isTrue);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      final pull = await tester.startGesture(const Offset(280, 150));
      await pull.moveBy(const Offset(0, 85));
      await tester.pump();
      expect(route.animation!.value, inExclusiveRange(0, 1));
      await pull.up();
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'the artwork follows the interactive return without moving either page',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const flight = ValueKey('flying image');
      const grid = ValueKey('grid bounds');
      const details = ValueKey('detail bounds');
      Widget image(double size) => Hero(
        tag: 'art',
        transitionOnUserGestures: true,
        createRectTween: (a, b) => RectTween(begin: a, end: b),
        flightShuttleBuilder: (_, __, ___, ____, _____) =>
            const ColoredBox(key: flight, color: Colors.blue),
        child: SizedBox.square(dimension: size),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {TargetPlatform.iOS: ArtworkPageTransitionsBuilder()},
            ),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              key: grid,
              body: Align(
                alignment: Alignment.bottomLeft,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).push(
                    ArtworkHeroRoute<void>(
                      builder: (ctx) => Scaffold(
                        key: details,
                        body: ArtworkEdgeBack(
                          child: Column(
                            children: [
                              image(280),
                              TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: const Text('back'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  child: image(72),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tapAt(const Offset(35, 570));
        await tester.pumpAndSettle();
      }

      await open();
      final drag = await tester.startGesture(const Offset(3, 180));
      await drag.moveBy(const Offset(90, 0));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(flight), findsOneWidget);
      final before = tester.getSize(find.byKey(flight)).width;
      await drag.moveBy(const Offset(220, 0));
      await tester.pump();
      expect(tester.getSize(find.byKey(flight)).width, lessThan(before));
      for (final key in [grid, details]) {
        expect(tester.getRect(find.byKey(key)).left, 0);
      }
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(find.byKey(details), findsOneWidget);
      expect(find.byKey(flight), findsNothing);
      await tester.dragFrom(const Offset(3, 180), const Offset(250, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(details), findsNothing);
      await open();
      await tester.tap(find.text('back'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(flight), findsOneWidget);
      expect(tester.getRect(find.byKey(details)).left, 0);
      await tester.pumpAndSettle();
      expect(find.byKey(details), findsNothing);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'only inward edge drags exit; center swipes page and edge taps pass through',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final edgeBack = userSetting.artworkRightEdgeBack;
      userSetting.artworkRightEdgeBack = true;
      addTearDown(() => userSetting.artworkRightEdgeBack = edgeBack);
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var index = 0, taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {TargetPlatform.iOS: ArtworkPageTransitionsBuilder()},
            ),
          ),
          home: Builder(
            builder: (context) => TextButton(
              child: const Text('open'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    body: ArtworkEdgeBack(
                      child: PageView(
                        onPageChanged: (value) => index = value,
                        children: List.generate(
                          3,
                          (_) => GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => taps++,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      await open();
      final pageContext = tester.element(find.byType(PageView));
      final route = ModalRoute.of(pageContext)!;
      expect(route.popGestureEnabled, isFalse);
      final preview = await tester.startGesture(const Offset(798, 200));
      await preview.moveBy(const Offset(-120, 0));
      await tester.pump();
      expect(route.animation!.value, inExclusiveRange(0, 1));
      expect(tester.getTopLeft(find.byType(PageView)).dx, lessThan(0));
      final previousPage = find.byType(TextButton);
      final firstPosition = tester.getTopLeft(previousPage).dx;
      expect(firstPosition, greaterThan(0));
      await preview.moveBy(const Offset(-90, 0));
      await tester.pump();
      expect(tester.getTopLeft(previousPage).dx, lessThan(firstPosition));
      await preview.cancel();
      await tester.pumpAndSettle();
      expect(route.animation!.isCompleted, isTrue);
      expect(route.navigator!.userGestureInProgress, isFalse);
      await tester.tapAt(const Offset(740, 200));
      expect(taps, 1);
      await tester.dragFrom(const Offset(400, 200), const Offset(-490, 0));
      await tester.pumpAndSettle();
      expect(index, 1);
      await tester.dragFrom(const Offset(735, 200), const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsOneWidget);
      expect(index, 1);
      await tester.dragFrom(const Offset(760, 200), const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsOneWidget);
      final lastIndex = index;
      await tester.dragFrom(const Offset(780, 200), const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
      expect(index, lastIndex);
      await open();
      userSetting.artworkRightEdgeBack = false;
      await tester.pump();
      await tester.dragFrom(const Offset(780, 200), const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsOneWidget);
      await tester.dragFrom(const Offset(2, 200), const Offset(180, 0));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
