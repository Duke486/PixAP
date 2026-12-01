import 'package:flutter/cupertino.dart' as Apple;
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pixez/component/apple_controls.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/er/hoster.dart';
import 'package:pixez/er/pixiv_image_source.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/network/network_mode.dart';

class NetworkSettingPage extends StatefulWidget {
  @override
  _NetworkSettingPageState createState() => _NetworkSettingPageState();
}

class _NetworkSettingPageState extends State<NetworkSettingPage> {
  int apiStatus = 0;
  int imgStatus = 0;
  String message = "";
  late String host;
  late TextEditingController editingController;

  @override
  void initState() {
    super.initState();
    host = "210.140.139.137";
    editingController = new TextEditingController();
    editingController.addListener(() {
      host = editingController.text.toString();
    });
    initNetCheck();
  }

  @override
  void dispose() {
    editingController.dispose();
    super.dispose();
  }

  initNetCheck() async {
    _apiCheck();
    _imgCheck();
  }

  _apiCheck() async {
    try {
      await apiClient.walkthroughIllusts();
      setState(() {
        apiStatus = 1;
      });
    } catch (e) {
      print(e);
      setState(() {
        apiStatus = 2;
      });
    }
  }

  _imgCheck() async {
    try {
      String url =
          "https://i.pximg.net/c/360x360_70/img-master/img/2016/04/29/03/33/27/56585648_p0_square1200.jpg";
      var dio = Dio(BaseOptions(headers: Hoster.header(url: url)));
      String trueUrl = PixivImageSource.resolve(
        url,
        networkMode: NetworkMode.compat,
        pictureSource: host,
      );
      dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          HttpClient httpClient = HttpClient();
          httpClient.badCertificateCallback =
              (X509Certificate cert, String host, int port) => true;
          return httpClient;
        },
      );
      await dio.download(
        trueUrl,
        (await getTemporaryDirectory()).path + "/s.png",
        onReceiveProgress: (min, max) {
          throw ok();
        },
        deleteOnError: true,
      );
    } catch (e) {
      if (e is ok) {
        setState(() {
          apiStatus = 1;
        });
      } else
        setState(() {
          message = e.toString();
          apiStatus = 2;
        });
    }
  }

  Color? _groupedBackground(BuildContext context) => Platform.isIOS
      ? Apple.CupertinoColors.systemGroupedBackground.resolveFrom(context)
      : null;

  void _apply() {
    host = editingController.text;
    _imgCheck();
  }

  @override
  Widget build(BuildContext context) {
    final background = _groupedBackground(context);
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: background,
        forceMaterialTransparency: inSettingsNavigation(context),
        leading: settingsBackButton(context),
        title: Text(I18n.of(context).network),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          SettingsSection(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                title: Text("app-api.pixiv.net"),
                subtitle: Text("Host:" + ApiClient.BASE_API_URL_HOST),
                trailing: _buildCheckIcon(apiStatus),
              ),
              const Divider(height: 0.5, indent: 16),
              ListTile(
                title: Text(ImageHost),
                subtitle: Text("Host:" + splashStore.host),
                trailing: _buildCheckIcon(imgStatus),
              ),
            ]),
          ),
          SettingsSection(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Apple.CupertinoTextField(
                controller: editingController,
                placeholder: "Host",
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Apple.CupertinoColors.tertiarySystemFill.resolveFrom(context),
                  borderRadius: BorderRadius.circular(8),
                ),
                onSubmitted: (_) => _apply(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Center(
              child: GlassActionButton(
                prominent: true,
                label: "apply",
                onPressed: _apply,
              ),
            ),
          ),
          if (message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Apple.CupertinoColors.systemRed.resolveFrom(context),
                    ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCheckIcon(int status) {
    if (status == 0) {
      return Apple.CupertinoActivityIndicator();
    } else if (status == 1) {
      return Icon(
        Apple.CupertinoIcons.check_mark,
        color: Apple.CupertinoColors.systemGreen.resolveFrom(context),
      );
    } else {
      return Icon(
        Apple.CupertinoIcons.exclamationmark_circle,
        color: Apple.CupertinoColors.systemRed.resolveFrom(context),
      );
    }
  }
}

class ok {}
