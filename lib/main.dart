import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:pixez/bridge/native_shell.dart';
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */
import 'dart:async';
import 'dart:io';
import 'package:pixez/component/ipad_surface.dart';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/er/illust_cacher.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/page/novel/history/novel_history_store.dart';
import 'package:pixez/page/novel/novel_rail.dart';
import 'package:pixez/page/splash/splash_page.dart';
import 'package:pixez/page/splash/splash_store.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/book_tag_store.dart';
import 'package:pixez/store/fullscreen_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/tag_history_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:rhttp/rhttp.dart';

final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();
final UserSetting userSetting = UserSetting();
final SaveStore saveStore = SaveStore();
final MuteStore muteStore = MuteStore();
final AccountStore accountStore = AccountStore();
final TagHistoryStore tagHistoryStore = TagHistoryStore();
final NovelHistoryStore novelHistoryStore = NovelHistoryStore();
final TopStore topStore = TopStore();
final BookTagStore bookTagStore = BookTagStore();
final SplashStore splashStore = SplashStore();
final Fetcher fetcher = new Fetcher();
final FullScreenStore fullScreenStore = FullScreenStore();

bool isLazyNovelMode = false;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isIOS) {
    await initializeAppleDevice();
    await DemoMode.initialize();
  }
  await Rhttp.init();
  await MmapCache.init();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      [Constants.displayName],
      await rootBundle.loadString('LICENSE'),
    );
  });

  runApp(const ProviderScope(child: MyApp()));
}

/// Strictly on-demand Flutter entrypoint launched ONLY by `LazyFlutterNovelPresenter`
/// when the user opens Novel (until P5's native Novel rewrite).
@pragma('vm:entry-point')
Future<void> novelMain() async {
  isLazyNovelMode = true;
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isIOS) {
    await initializeAppleDevice();
    await DemoMode.initialize();
  }
  await Rhttp.init();
  await MmapCache.init();
  runApp(const ProviderScope(child: MyApp(lazyNovelOnly: true)));
}

class MyApp extends StatefulWidget {
  final bool lazyNovelOnly;
  const MyApp({super.key, this.lazyNovelOnly = false});
  @override
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void dispose() {
    saveStore.dispose();
    topStore.dispose();
    fetcher.stop();
    subscription.cancel();
    super.dispose();
  }

  late StreamSubscription<String> subscription;
  late final Future<void> _initialAccount;

  @override
  void initState() {
    subscription = topStore.topStream.listen((event) {
      if (event == "main") {
        setState(() {});
      }
    });
    userSetting.askInit();
    userSetting.init();
    _initialAccount = accountStore.fetch();
    bookTagStore.init();
    muteStore.init();

    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return _buildMaterial(context);
  }

  Widget _buildMaterial(BuildContext context) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        statusBarColor: Colors.transparent,
      ),
    );
    return Observer(
      builder: (context) {
        final Color primary = userSetting.seedColor;
        final ColorScheme lightColorScheme = ColorScheme.fromSeed(seedColor: primary);
        final ColorScheme darkColorScheme = ColorScheme.fromSeed(
          seedColor: primary,
          brightness: Brightness.dark,
        );
                final brightness = SchedulerBinding
                    .instance
                    .platformDispatcher
                    .platformBrightness;
                if (userSetting.themeInitState != 1) {
                  return Container(
                    color: brightness == Brightness.dark
                        ? Colors.black
                        : Colors.white,
                    child: Center(
                      child: Material(child: Apple.CupertinoActivityIndicator()),
                    ),
                  );
                }
                return MaterialApp(
                  debugShowCheckedModeBanner: false,
                  navigatorObservers: [
                    routeObserver,
                    nativeShell,
                  ],
                  locale: userSetting.locale,
                  home: Builder(
                    builder: (context) {
                      return AnnotatedRegion<SystemUiOverlayStyle>(
                        value: SystemUiOverlayStyle(
                          systemNavigationBarColor: Colors.transparent,
                          systemNavigationBarDividerColor: Colors.transparent,
                          systemNavigationBarContrastEnforced: false,
                          statusBarColor: Colors.transparent,
                        ),
                        child: widget.lazyNovelOnly
                            ? _LazyNovelBootstrap(accountReady: _initialAccount)
                            : SplashPage(accountReady: _initialAccount),
                      );
                    },
                  ),
                  title: Constants.displayName,
                  builder: (context, child) {
                    if (Platform.isIOS) {
                      final theme = Theme.of(context);
                      final dark = theme.brightness == Brightness.dark;
                      final groupedBg = dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
                      final cardSurface = dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
                      final scheme = ColorScheme.fromSeed(
                        seedColor: Colors.grey, brightness: theme.brightness,
                        dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
                      ).copyWith(primary: theme.colorScheme.primary, onPrimary: theme.colorScheme.onPrimary,
                        primaryContainer: theme.colorScheme.primaryContainer, onPrimaryContainer: theme.colorScheme.onPrimaryContainer,
                        surface: cardSurface, surfaceContainerLow: cardSurface, surfaceTint: Colors.transparent);
                      child = Theme(data: theme.copyWith(colorScheme: scheme,
                        appBarTheme: theme.appBarTheme.copyWith(
                          centerTitle: true, elevation: 0, scrolledUnderElevation: 0,
                          actionsPadding: const EdgeInsetsDirectional.only(end: 8),
                          backgroundColor: groupedBg, foregroundColor: scheme.onSurface,
                        ),
                        primaryColor: scheme.primary, scaffoldBackgroundColor: groupedBg,
                        canvasColor: groupedBg, cardColor: cardSurface,
                        chipTheme: theme.chipTheme.copyWith(backgroundColor: cardSurface),
                        dialogTheme: theme.dialogTheme.copyWith(backgroundColor: cardSurface),
                      ), child: child ?? const SizedBox.shrink());
                    }
                    I18n.context = context;
                    return child ?? const SizedBox.shrink();
                  },
                  themeMode: userSetting.themeMode,
                  theme: ThemeData(
                    brightness: Brightness.light,
                    useMaterial3: true,
                    primaryColor: lightColorScheme.primary,
                    colorScheme: lightColorScheme,
                    scaffoldBackgroundColor: lightColorScheme.surface,
                    cardColor: lightColorScheme.surfaceContainer,
                    chipTheme: ChipThemeData(
                      backgroundColor: lightColorScheme.surface,
                    ),
                    canvasColor: lightColorScheme.surfaceContainer,
                    dialogTheme: DialogThemeData(
                      backgroundColor: lightColorScheme.surfaceContainer,
                    ),
                  ),
                  darkTheme: ThemeData(
                    brightness: Brightness.dark,
                    useMaterial3: true,
                    scaffoldBackgroundColor: userSetting.isAMOLED
                        ? Colors.black
                        : null,
                    // tabBarTheme: TabBarTheme(dividerColor: Colors.transparent),
                    tabBarTheme: TabBarThemeData(
                      dividerColor: Colors.transparent,
                    ),
                    colorScheme: darkColorScheme,
                  ),
                  localizationsDelegates: [
                    AppLocalizations.delegate,
                    ...GlobalMaterialLocalizations.delegates,
                  ],
                  supportedLocales: AppLocalizations.supportedLocales,
                );
      },
    );
  }
}

class _LazyNovelBootstrap extends StatefulWidget {
  final Future<void> accountReady;
  const _LazyNovelBootstrap({required this.accountReady});

  @override
  State<_LazyNovelBootstrap> createState() => _LazyNovelBootstrapState();
}

class _LazyNovelBootstrapState extends State<_LazyNovelBootstrap> {
  static const _hostChannel = MethodChannel('pixez/novelHost');
  bool _ready = false;
  String? _pendingUrl;

  @override
  void initState() {
    super.initState();
    _hostChannel.setMethodCallHandler((call) async {
      if (call.method == 'openNovelUrl' && call.arguments is String) {
        final raw = call.arguments as String;
        if (_ready && mounted) {
          final uri = Uri.tryParse(raw);
          if (uri != null) {
            Leader.pushWithUri(context, uri);
          }
        } else {
          _pendingUrl = raw;
        }
      }
      return null;
    });
    widget.accountReady.whenComplete(() {
      if (!mounted) return;
      setState(() => _ready = true);
      final pending = _pendingUrl;
      _pendingUrl = null;
      if (pending != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final uri = Uri.tryParse(pending);
          if (uri != null) {
            Leader.pushWithUri(context, uri);
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(
        body: Center(child: Apple.CupertinoActivityIndicator()),
      );
    }
    return NovelRail();
  }
}
