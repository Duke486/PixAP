import 'package:pixez/component/pixiv_image.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:pixez/component/glass_sheet.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

class _Comments extends DioForNative {
  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    final reply = path.endsWith('/replies');
    return Response(
      requestOptions: RequestOptions(path: path),
      data:
          {
                'comments': [
                  {
                    'id': reply ? 2 : 1,
                    'comment': reply ? 'inner' : 'outer',
                    'date': '2026-11-28T10:00:00Z',
                    'user': {
                      'id': 1,
                      'name': reply ? 'child author' : 'parent author',
                      'account': 'author',
                      'profile_image_urls': {
                        'medium': 'https://example.invalid/avatar',
                      },
                    },
                    'has_replies': !reply,
                  },
                ],
              }
              as T,
    );
  }
}

void main() {
  testWidgets(
    'comment panel anchors to the phone bottom, centers on iPad, expands replies and dismisses by its handle',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.devicePixelRatio = 1;
      final messenger = tester.binding.defaultBinaryMessenger;
      const device = MethodChannel('pixez/device');
      var phone = true;
      messenger.setMockMethodCallHandler(device, (_) async => phone);
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      pixivCacheManager = null;
      apiClient.httpClient = _Comments();
      addTearDown(() async {
        phone = false;
        await initializeAppleDevice();
        messenger.setMockMethodCallHandler(device, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      });
      for (final size in [const Size(390, 844), const Size(1024, 900)]) {
        phone = size.width < 600;
        await initializeAppleDevice();
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'CN'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showArtworkComments(ctx, 42),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        final panel = tester.getRect(find.byType(GlassPanel).first);
        if (phone) {
          expect(panel.bottom, size.height);
        } else {
          expect(panel.center, size.center(Offset.zero));
        }
        final strings = AppLocalizations.of(
          tester.element(find.byType(CommentPage)),
        )!;
        await tester.tap(find.text(strings.view_replies));
        await tester.pump();
        await tester.pump();
        final parent = tester.getTopLeft(find.text('parent author'));
        final child = tester.getTopLeft(find.text('child author'));
        expect(child.dx, greaterThan(parent.dx));
        expect(child.dy, greaterThan(parent.dy));
        expect(find.byType(CommentPage), findsOneWidget);
        await tester.dragFrom(
          Offset(panel.center.dx, panel.top + 16),
          const Offset(0, 90),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CommentPage), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
