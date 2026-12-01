import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/page/picture/artwork_edge_back.dart';

void main() {
  testWidgets(
    'artwork corners interpolate while opening and during an interactive Cupertino edge return',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const rounded = BorderRadius.vertical(top: Radius.circular(22));
      const tag = 'rounded-card';
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(ctx).push(
                  ArtworkHeroRoute<void>(
                    builder: (_) => const ArtworkEdgeBack(
                      child: Center(
                        child: NullHero(
                          tag: tag,
                          child: SizedBox.square(dimension: 260),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const NullHero(
                  tag: tag,
                  radius: rounded,
                  child: SizedBox.square(dimension: 75),
                ),
              ),
            ),
          ),
        ),
      );
      double radius() => tester
          .widgetList<ClipRRect>(find.byType(ClipRRect))
          .map((clip) => clip.borderRadius.resolve(TextDirection.ltr).topLeft.x)
          .singleWhere((value) => value > 0 && value < 22);
      await tester.tapAt(const Offset(30, 32));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final opening = radius();
      await tester.pump(const Duration(milliseconds: 50));
      expect(radius(), lessThan(opening));
      await tester.pumpAndSettle();

      final edgeBack = await tester.startGesture(const Offset(3, 240));
      await edgeBack.moveBy(const Offset(100, 0));
      await tester.pump();
      await tester.pump();
      final returning = radius();
      await edgeBack.moveBy(const Offset(160, 0));
      await tester.pump();
      expect(radius(), greaterThan(returning));
      await edgeBack.up();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
