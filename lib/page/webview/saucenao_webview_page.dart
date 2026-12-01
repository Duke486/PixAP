import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/native_content_page.dart';
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/i18n.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:url_launcher/url_launcher_string.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/utils/webview.dart';
import 'package:image/image.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pixez/er/leader.dart';

class SauncenaoWebview extends StatefulWidget {
  final String? path;
  const SauncenaoWebview({this.path});

  @override
  State<SauncenaoWebview> createState() => _SauncenaoWebviewState();
}

class _SauncenaoWebviewState extends State<SauncenaoWebview> {
  var _url = "https://saucenao.com/";
  var progressValue = 0.0;
  late final WebViewController _webViewController;
  String? _path;
  String? compressedPath;

  @override
  void initState() {
    _path = widget.path;
    _url = _path == null
        ? "https://saucenao.com/"
        : "https://saucenao.com/search.php";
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
        onPageFinished: (String url) {},
        onWebResourceError: (WebResourceError error) {},
        onNavigationRequest: (NavigationRequest request) {
          if (!mounted) return NavigationDecision.prevent;
          var uri = Uri.parse(request.url);
          if (uri.scheme == "pixiv") {
            Leader.pushWithUri(context, uri);
            Navigator.of(context).pop("OK");
            return NavigationDecision.prevent;
          } else if (uri.host.contains("pixiv")) {
            Leader.pushWithUri(context, uri);
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ),
      load: _path != null
          ? _loadSearch
          : () => _webViewController.loadRequest(Uri.parse(_url)),
    );
  }

  Future<void> _loadSearch() async {
    try {
      String host = "saucenao.com";
      Dio dio = Dio(
        BaseOptions(
          baseUrl: "https://saucenao.com",
          headers: {HttpHeaders.hostHeader: host},
        ),
      );
      // if (!userSetting.networkMode.usesCompatibleConnection) {
      //   dio.options.baseUrl = "https://$host";
      // } else {
      //   dio.httpClientAdapter = await ApiClient.createCompatibleClient();
      // }
      if (compressedPath == null) {
        final tmpPath =
            "${(await getTemporaryDirectory()).path}/${DateTime.now().millisecondsSinceEpoch}.jpg";
        await File(
          tmpPath,
        ).writeAsBytes(compressImage(await File(_path!).readAsBytes()));
        compressedPath = tmpPath;
      }
      var formData = FormData();
      formData.files.addAll([
        MapEntry("file", await MultipartFile.fromFile(compressedPath!)),
      ]);

      Response response = await dio.post('/search.php', data: formData);
      if (!mounted) return;
      String html = response.data;
      await _webViewController.loadHtmlString(
        html,
        baseUrl: "https://saucenao.com/",
      );
    } catch (e) {
      if (!mounted) return;
      NativeFeedback.showText(text: e.toString());
      print(e);
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void openLink() async {
      try { await launchUrlString(_url); }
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
      return NativeContentPage(route: 'saucenao_webview_page', title: 'SauceNAO', actions: [
        NativeToolbarAction('safari', strings.open_link, openLink),
        NativeToolbarAction('arrow.clockwise', strings.refresh, _webViewController.reload),
      ], child: body);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text('SauceNAO'),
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

  Uint8List compressImage(Uint8List originImageBytes) {
    var originImage = decodeImage(originImageBytes);
    var originWidth = originImage!.width;
    var originHeight = originImage.height;
    int newWidth, newHeight;
    if (originWidth < 720 || originHeight < 720) {
      newWidth = originWidth;
      newHeight = originHeight;
    } else if (originWidth > originHeight) {
      newHeight = 720;
      newWidth = originWidth * newHeight ~/ originHeight;
    } else {
      newWidth = 720;
      newHeight = originHeight * newWidth ~/ originWidth;
    }
    var newImage = copyResize(originImage, width: newWidth, height: newHeight);
    return encodeJpg(newImage, quality: 75);
  }
}
