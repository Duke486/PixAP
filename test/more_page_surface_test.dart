import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/settings_navigation.dart';

void main() {
  testWidgets('settings back control fits the header and paints without a platform view', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
      onPressed: () => pushSetting(context, Builder(builder: (detail) =>
        Scaffold(appBar: AppBar(leading: settingsBackButton(detail)), body: const Text('settings')))),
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
  testWidgets('settings detail routes preserve native transition and pop state', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
      onPressed: () => pushSetting(context, const Scaffold(body: Text('Detail'))),
      child: const Text('open'),
    ))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final context = tester.element(find.text('Detail'));
    final route = ModalRoute.of(context)!;
    expect(inSettingsNavigation(context), isTrue);
    expect(route.transitionDuration, greaterThan(Duration.zero));
    expect(route.canPop, isTrue);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
