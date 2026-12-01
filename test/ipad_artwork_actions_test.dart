import 'package:flutter/cupertino.dart' as Apple;
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:pixez/component/apple_controls.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/network/demo_catalog.dart';
import 'package:pixez/page/picture/artwork_action_menu.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/page/picture/user_follow_button.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

void main() {
  testWidgets(
    'native artwork menu offers page selection only for multipage works',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        debugDefaultTargetPlatformOverride = null;
      });
      var selections = 0;
      for (final multipage in [false, true]) {
        final work = Illusts.fromJson(DemoCatalog.instance.work(1))
          ..metaPages = [
            if (multipage)
              ...List.generate(2, (_) => MetaPages(imageUrls: null)),
          ];
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ArtworkActionMenu(
              artwork: work,
              selectPages: () => selections++,
            ),
          ),
        );
        final menu = tester.widget<AppleMenuButton>(
          find.byType(AppleMenuButton),
        );
        expect(menu.parameters['symbols'], [
          if (multipage) 'square.and.arrow.down',
          'doc.on.doc',
          'square.and.arrow.up',
          'link',
          'nosign',
          'flag',
        ]);
        expect(menu.parameters['destructiveFrom'], multipage ? 4 : 3);
        if (multipage) menu.onChange(0);
      }
      expect(selections, 1);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('artwork actions have normal touch sizes on iPad', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 800);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    addTearDown(() {
      tester.view.reset();
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    });

    final follow = Completer<Null>();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ArtworkCommentButton(id: 42),
                UserFollowButton(
                  id: 42,
                  followed: false,
                  glass: true,
                  onPressed: () => follow.future,
                  onConfirm: (_, _) {},
                ),
                GalleryFavoriteButton(
                  heroTag: 42,
                  onPressed: () {},
                  child: const Icon(Icons.favorite_border),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final comments = find.byType(ArtworkCommentButton);
    expect(tester.getSize(comments).height, greaterThanOrEqualTo(44));
    expect(
      find.descendant(of: comments, matching: find.byType(UiKitView)),
      findsNothing,
    );
    expect(
      tester.getSize(find.byType(GalleryFavoriteButton)),
      const Size.square(56),
    );

    final followButton = find.byType(UserFollowButton);
    expect(
      find.descendant(of: followButton, matching: find.byType(UiKitView)),
      findsNothing,
    );
    expect(
      find.descendant(of: followButton, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    await tester.tap(followButton);
    await tester.pump();
    expect(find.byType(Apple.CupertinoActivityIndicator), findsOneWidget);
    follow.complete(null);
    await tester.pump();
    expect(find.byType(Apple.CupertinoActivityIndicator), findsNothing);

    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
