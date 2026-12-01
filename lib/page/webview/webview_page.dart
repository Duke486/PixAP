import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/native_content_page.dart';
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/i18n.dart';
import 'dart:io';

import 'package:url_launcher/url_launcher_string.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/utils/webview.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/main.dart';

class WebViewPage extends StatefulWidget {
  final String url;

  const WebViewPage({Key? key, required this.url}) : super(key: key);

  @override
  _WebViewPageState createState() => _WebViewPageState();
}

class _WebViewPageState extends State<WebViewPage> {
  late final WebViewController _webViewController;
  double progressValue = 0.0;
  bool _handlingLogin = false;

  @override
  void initState() {
    super.initState();
    _webViewController = WebViewController();
    initializeWebViewController(
      _webViewController,
      isActive: () => mounted,
      navigationDelegate: NavigationDelegate(
        onProgress: (int progress) {
          if (!mounted) return;
          setState(() {
            progressValue = progress / 100;
          });
        },
        onPageStarted: (String url) {},
        onPageFinished: (String url) async {
          if (!mounted) return;
          final uri = Uri.parse(url);
          if (userSetting.oauthNetworkMode.usesCompatibleConnection &&
              uri.host == "accounts.pixiv.net") {
            _webViewController.runJavaScript("""
javascript:(function() {
 let forms = document.getElementsByTagName('form'); 
 for (let name of forms) {
    if (name['method'] === 'post' || name['method'] === 'POST') {
        name.style.display = 'none';
    }
  
}
 let list = document.getElementsByClassName("sns-button-list");
 for (let name of list) {
        name.style.display = 'none';
} 
  })()
""");
          }
        },
        onWebResourceError: (WebResourceError error) {},
        onNavigationRequest: (NavigationRequest request) async {
          if (!mounted) return NavigationDecision.prevent;
          final uri = Uri.parse(request.url);
          final redirect = Platform.isIOS ? pixivLoginRedirect(uri) : null;
          if (redirect != null && redirect.host.contains('account')) {
            if (!_handlingLogin) {
              _handlingLogin = true;
              final loggedIn = await Leader.pushWithUri(context, redirect);
              if (!loggedIn) _handlingLogin = false;
            }
            return NavigationDecision.prevent;
          }
          if (uri.scheme == "pixiv") {
            Leader.pushWithUri(context, uri);
            Navigator.of(context).pop("OK");
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ),
      load: () => _webViewController.loadRequest(Uri.parse(widget.url)),
    );
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void openLink() async {
      try { await launchUrlString(widget.url); }
      catch (e) { NativeFeedback.showText(text: e.toString(), kind: 'error'); }
    }
    final body = Builder(
        builder: (BuildContext context) {
          return Column(
            children: [
              Visibility(
                visible: progressValue < 1.0,
                child: LinearProgressIndicator(value: progressValue),
              ),
              Expanded(child: WebViewWidget(controller: _webViewController)),
            ],
          );
        },
      );
    if (Platform.isIOS) {
      final strings = I18n.of(context);
      return NativeContentPage(route: 'webview_page', title: I18n.of(context).login, actions: [
        NativeToolbarAction('safari', strings.open_link, openLink),
        NativeToolbarAction('arrow.clockwise', strings.refresh, _webViewController.reload),
      ], child: body);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(I18n.of(context).login),
        actions: <Widget>[
          IconButton(
            tooltip: I18n.of(context).open_link, icon: Icon(Apple.CupertinoIcons.compass),
            onPressed: openLink,
          ),
          IconButton(
            tooltip: I18n.of(context).refresh, icon: Icon(Apple.CupertinoIcons.refresh),
            onPressed: () => _webViewController.reload(),
          ),
        ],
      ),
      body: body,
    );
  }
}
