import 'package:flutter/cupertino.dart' as Apple;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/detail_jump_button.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

void main() {
  testWidgets(
    'a visible information card never offers a downward jump as back to top',
    (tester) async {
      final scroll = ScrollController();
      final anchor = GlobalKey();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Stack(
              children: [
                ListView(
                  controller: scroll,
                  children: [
                    const SizedBox(height: 235),
                    SizedBox(key: anchor, height: 80),
                    const SizedBox(height: 1400),
                  ],
                ),
                DetailJumpButton(anchorKey: anchor, scrollController: scroll),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Apple.CupertinoIcons.chevron_up), findsNothing);
      scroll.jumpTo(85);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Apple.CupertinoIcons.chevron_up));
      await tester.pumpAndSettle();
      expect(scroll.offset, scroll.position.minScrollExtent);
      expect(find.byIcon(Apple.CupertinoIcons.chevron_up), findsNothing);
    },
  );
}
