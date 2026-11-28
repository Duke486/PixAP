import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/home_aurora.dart';
import 'package:pixez/component/more_page_surface.dart';

void main() {
  testWidgets('settings back control fits the header and paints without a platform view', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
      onPressed: () => MorePageSurface.push(context, Builder(builder: (detail) =>
        Scaffold(appBar: AppBar(leading: MorePageSurface.backButton(detail)), body: const Text('settings')))),
      child: const Text('open'),
    ))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final back = find.byTooltip('Back');
    expect(tester.getSize(back), const Size.square(44));
    expect(find.descendant(of: back, matching: find.byType(UiKitView)), findsNothing);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets('split detail reuses the home canvas; standalone detail supplies one', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const page = MorePageSurface(child: Scaffold(body: Text('Detail')));
    for (final split in [true, false]) {
      await tester.pumpWidget(MaterialApp(home: split
          ? const Stack(children: [Positioned.fill(child: HomeAurora()),
              MorePageSurface(useHomeCanvas: true, child: page)])
          : page));
      expect(find.byType(HomeAurora), findsOneWidget);
      final context = tester.element(find.text('Detail'));
      expect(Theme.of(context).scaffoldBackgroundColor, Colors.transparent);
      expect(Theme.of(context).appBarTheme.backgroundColor, Colors.transparent);
    }
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
