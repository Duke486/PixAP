import 'package:flutter/services.dart';
import 'package:pixez/bridge/native_artwork_detail_bridge.dart';
import 'package:pixez/bridge/native_feedback.dart';
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful, but WITHOUT ANY
 *  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 *  FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with
 *  this program. If not, see <http://www.gnu.org/licenses/>.
 */

import 'dart:convert';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/network/oauth_client.dart';
import 'package:pixez/page/hello/hello_page.dart';
import 'package:pixez/page/hello/setting/save_eval_page.dart';
import 'package:pixez/page/login/login_page.dart';
import 'package:pixez/page/novel/series/novel_series_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/series/illust_series_page.dart';
import 'package:pixez/page/soup/soup_page.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/page/webview/account_deletion_webview_page.dart';
import 'package:pixez/page/webview/webview_page.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';

class Leader {
  static Future<void> pushUntilHome(BuildContext context, {bool startup = false}) async {
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      startup && Platform.isIOS
          ? CupertinoPageRoute<void>(builder: (_) => HelloPage())
          : MaterialPageRoute<void>(builder: (_) => HelloPage()),
      (route) => false,
    );
  }

  static popUtilHome(BuildContext context) {
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  static Future<bool> pushWithUri(BuildContext context, Uri link) async {
    // https://www.pixiv.net/novel/series/$id
    if (link.path.contains("novel") && link.path.contains("series")) {
      final id = int.tryParse(link.pathSegments.last);
      if (id != null) {
        Leader.push(context, NovelSeriesPage(id));
        return true;
      }
    }
    // https://www.pixiv.net/user/4004637/series/266067
    if (link.path.contains("series") && link.path.contains("user")) {
      final id = int.tryParse(link.pathSegments.last);
      if (id != null) {
        Leader.push(context, IllustSeriesPage(id: id));
        return true;
      }
    }
    if (link.host == "script" && link.scheme == "pixez") {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) {
            return SaveEvalPage(
              eval: link.queryParameters["code"] != null
                  ? String.fromCharCodes(
                      base64Decode(link.queryParameters["code"]!),
                    )
                  : null,
            );
          },
        ),
      );
      return true;
    }
    if (link.host == "i.pximg.net") {
      final id = int.tryParse(
        link.pathSegments.last.split(".").first.split("_").first,
      );
      if (id != null) {
        await Leader.push(context, IllustLightingPage(id: id));
        return true;
      }
    }
    if (link.host == "pixiv.me") {
      try {
        NativeFeedback.showText(text: "Pixiv me...");
        var dio = Dio();
        Response response = await dio.getUri(link);
        if (response.isRedirect == true) {
          Uri source = response.realUri;
          LPrinter.d("here we go pixiv me:" + source.toString());
          return await pushWithUri(context, source);
        }
      } catch (e) {
        try {
          launchUrlString(link.toString());
        } catch (e) {}
      }
      return true;
    }
    if (link.host.contains("pixivision.net")) {
      Leader.push(
        context,
        SoupPage(
          url: link.toString().replaceAll("pixez://", "https://"),
          spotlight: null,
        ),
      );
      return true;
    }
    if (link.scheme == "pixiv") {
      if (link.host.contains("account")) {
        try {
          NativeFeedback.showText(text: "working....");
          String code = link.queryParameters['code']!;
          LPrinter.d("here we go:" + code);
          Response response = await oAuthClient.code2Token(code);
          AccountResponse accountResponse = Account.fromJson(
            response.data,
          ).response;
          final user = accountResponse.user;
          AccountProvider accountProvider = new AccountProvider();
          await accountProvider.open();
          var accountPersist = AccountPersist(
            userId: user.id,
            userImage: user.profileImageUrls.px170x170,
            accessToken: accountResponse.accessToken,
            refreshToken: accountResponse.refreshToken,
            deviceToken: "",
            passWord: "no more",
            name: user.name,
            account: user.account,
            mailAddress: user.mailAddress,
            isPremium: user.isPremium ? 1 : 0,
            xRestrict: user.xRestrict,
            isMailAuthorized: user.isMailAuthorized ? 1 : 0,
          );
          await accountProvider.insert(accountPersist);
          await accountStore.fetch();
          NativeFeedback.showText(text: "Login Success");
          if (context.mounted && Platform.isIOS) {
            pushUntilHome(context);
          }
          return true;
        } catch (e) {
          LPrinter.d(e);
          NativeFeedback.showText(text: e.toString());
        }
      } else if (link.host.contains("illusts") ||
          link.host.contains("user") ||
          link.host.contains("novel")) {
        return _parseUriContent(context, link);
      }
    } else if (link.scheme.contains("http")) {
      return _parseUriContent(context, link);
    } else if (link.scheme == "pixez") {
      return _parseUriContent(context, link);
    }
    return false;
  }

  static bool _parseUriContent(BuildContext context, Uri link) {
    if (link.host.contains('illusts')) {
      var idSource = link.pathSegments.last;
      try {
        int id = int.parse(idSource);
        Leader.push(context, IllustLightingPage(id: id));
      } catch (e) {}
      return true;
    } else if (link.host.contains('user')) {
      var idSource = link.pathSegments.last;
      try {
        int id = int.parse(idSource);
        Leader.push(context, UsersPage(id: id));
      } catch (e) {}
      return true;
    } else if (link.host.contains("novel")) {
      try {
        int id = int.parse(link.pathSegments.last);
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(
            builder: (context) {
              return NovelViewerPage(id: id);
            },
          ),
        );
        return true;
      } catch (e) {
        LPrinter.d(e);
      }
    } else if (link.host.contains('pixiv')) {
      if (link.path.contains("artworks")) {
        List<String> paths = link.pathSegments;
        int index = paths.indexOf("artworks");
        if (index != -1) {
          try {
            int id = int.parse(paths[index + 1]);
            Leader.push(context, IllustLightingPage(id: id));
            return true;
          } catch (e) {
            LPrinter.d(e);
          }
        }
      }
      if (link.path.contains("users")) {
        List<String> paths = link.pathSegments;
        int index = paths.indexOf("users");
        if (index != -1) {
          try {
            int id = int.parse(paths[index + 1]);
            Leader.push(context, UsersPage(id: id));
            return true;
          } catch (e) {
            print(e);
          }
        }
      }
      if (link.queryParameters['illust_id'] != null) {
        try {
          var id = link.queryParameters['illust_id'];
          Leader.push(context, IllustLightingPage(id: int.parse(id!)));
          return true;
        } catch (e) {}
      }
      if (link.queryParameters['id'] != null) {
        if (link.pathSegments.length == 1 &&
            link.pathSegments[0] == "info.php") {
          try {
            NativeFeedback.showText(text: "info.php not supported yet");
            SharePlus.instance.share(
              ShareParams(
                text: link.toString(),
                sharePositionOrigin: Rect.zero,
              ),
            );
            return true;
          } catch (e) {}
        }
        try {
          var id = link.queryParameters['id'];
          if (!link.path.contains("novel"))
            Leader.push(context, UsersPage(id: int.parse(id!)));
          else
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(
                builder: (context) {
                  return NovelViewerPage(id: int.parse(id!), novelStore: null);
                },
              ),
            );
          return true;
        } catch (e) {}
      }
      if (link.pathSegments.length >= 2) {
        String i = link.pathSegments[link.pathSegments.length - 2];
        if (i == "i") {
          try {
            int id = int.parse(link.pathSegments[link.pathSegments.length - 1]);
            Leader.push(context, IllustLightingPage(id: id));
            return true;
          } catch (e) {}
        } else if (i == "u") {
          try {
            int id = int.parse(link.pathSegments[link.pathSegments.length - 1]);
            Leader.push(context, UsersPage(id: id));
            return true;
          } catch (e) {}
        } else if (i == "tags") {
          try {
            String tag = link.pathSegments[link.pathSegments.length - 1];
            if (Platform.isIOS) {
              NativeArtworkDetailBridge.openSearchResult(word: tag);
              return true;
            }
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(
                builder: (context) {
                  return ResultPage(word: tag);
                },
              ),
            );
            return true;
          } catch (e) {}
        }
      }
    }
    return false;
  }

  static Future<dynamic> pushWithScaffold(
    context,
    Widget widget, {
    Widget? icon,
    Widget? title,
  }) {
    if (Platform.isIOS) {
      return Navigator.of(context).push(
        CupertinoPageRoute(builder: (context) => Scaffold(body: widget)),
      );
    }
    return Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (context) => Scaffold(body: widget)));
  }

  static Future<dynamic> push(
    context,
    Widget widget, {
    Widget? icon,
    Widget? title,
    bool forceSkipWrap = false,
  }) {
    if (Platform.isIOS) {
      if (widget is IllustLightingPage) {
        final illust = widget.store?.illusts;
        if (illust != null) {
          return NativeArtworkDetailBridge.openArtworkPager(
            illusts: [illust],
            initialIndex: 0,
          );
        }
        return NativeArtworkDetailBridge.openSingleArtworkById(widget.id);
      }
      if (widget is ResultPage) {
        return NativeArtworkDetailBridge.openSearchResult(
          word: widget.word,
          translatedName: widget.translatedName,
        );
      }
      if (widget is LoginPage) {
        return NativeArtworkDetailBridge.openLogin();
      }
      if (widget is WebViewPage) {
        return NativeArtworkDetailBridge.openWebView(
          url: widget.url,
          isAuth: true,
        );
      }
      if (widget is AccountDeletionPage) {
        return NativeArtworkDetailBridge.openWebView(
          url: 'https://www.pixiv.net/leave_pixiv.php',
        );
      }
      if (widget is UsersPage) {
        return const MethodChannel('pixez/rootShell')
            .invokeMethod<void>('openUserProfile', widget.id);
      }
      if (widget is SoupPage) {
        if (widget.spotlight != null) {
          return NativeArtworkDetailBridge.openSpotlightArticle(widget.spotlight!);
        }
        final parsedId = int.tryParse(
              Uri.tryParse(widget.url)?.pathSegments.lastWhere(
                        (s) => s.isNotEmpty,
                        orElse: () => '',
                      ) ??
                  '',
            ) ??
            0;
        return const MethodChannel('pixez/rootShell').invokeMethod<void>(
          'openSpotlight',
          {
            'id': parsedId,
            'title': parsedId > 0 ? 'Pixivision #$parsedId' : 'Pixivision',
            'articleUrl': widget.url,
          },
        );
      }
      return Navigator.of(context).push(
        CupertinoPageRoute(builder: (context) => widget),
      );
    }
    return Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (context) => Scaffold(body: widget)));
  }
}
