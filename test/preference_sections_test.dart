import 'package:flutter/cupertino.dart' show CupertinoListSection;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/glass_form_control.dart';
import 'package:pixez/component/more_page_surface.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/hello/setting/setting_page.dart';
import 'package:pixez/page/network/network_page.dart';
import 'package:pixez/page/theme/theme_page.dart';
import 'package:pixez/models/board_info.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'iPad menu replaces its detail root and only deeper pages can pop',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 1000);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      BoardInfo.boardDataLoaded = true;
      addTearDown(() {
        BoardInfo.boardDataLoaded = false;
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      SharedPreferences.setMockInitialValues({});
      await Prefer.init();
      await userSetting.init();
      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('zh', 'CN'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingPage(),
        ),
      );
      await tester.pumpAndSettle();
      final prefs = find.byType(SettingQualityPage);
      expect(Navigator.of(tester.element(prefs)).canPop(), isFalse);
      await tester.tap(find.text('网络'));
      await tester.pumpAndSettle();
      expect(
        Navigator.of(tester.element(find.byType(NetworkPage))).canPop(),
        isTrue,
      );
      final themeTitle = AppLocalizations.of(
        tester.element(find.byType(SettingPage)),
      )!.theme;
      await tester.tap(find.text(themeTitle));
      await tester.pump();
      expect(find.byType(NetworkPage), findsNothing);
      expect(
        Navigator.of(tester.element(find.byType(ThemePage))).canPop(),
        isFalse,
      );
      await tester.tap(find.text('偏好设置'));
      await tester.pump();
      expect(Navigator.of(tester.element(prefs)).canPop(), isFalse);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'preferences align back, title and trailing choices while retaining the four quality controls',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(820, 960);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      SharedPreferences.setMockInitialValues({});
      await Prefer.init();
      await userSetting.init();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  MorePageSurface.push(context, SettingQualityPage()),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final header = find.byType(AppBar);
      final title = find.descendant(of: header, matching: find.text('偏好设置'));
      expect(
        tester.getCenter(title).dx,
        closeTo(tester.getCenter(header).dx, 1),
      );
      final back = find.descendant(
        of: header,
        matching: find.byType(IconButton),
      );
      expect(tester.getCenter(back).dx, lessThan(45));
      expect(tester.widget<AppBar>(find.byType(AppBar)).centerTitle, isTrue);
      final quality = find.ancestor(
        of: find.text('作品画质'),
        matching: find.byType(CupertinoListSection),
      );
      final choices = find.descendant(
        of: quality,
        matching: find.byType(SettingSelectMenu),
      );
      expect(choices, findsNWidgets(4));
      final right = tester.getRect(choices.first).right;
      for (var i = 1; i < 4; i++) {
        expect(tester.getRect(choices.at(i)).right, closeTo(right, 1));
      }
      final control = find.descendant(
        of: choices.first,
        matching: find.byType(GlassChoice),
      );
      tester.widget<GlassChoice>(control).onSelect(0);
      await tester.pump();
      expect(userSetting.feedPreviewQuality, 0);
      expect(userSetting.pictureQuality, 2);
      expect(
        tester.getTopLeft(find.text('网络')).dy,
        lessThan(tester.getTopLeft(find.text('作品画质')).dy),
      );
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      tester.view.reset();
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    },
  );
}
