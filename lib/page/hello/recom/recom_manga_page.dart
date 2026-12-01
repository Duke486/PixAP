import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/i18n.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';

class RecomMangaPage extends StatefulWidget {
  const RecomMangaPage({Key? key}) : super(key: key);

  @override
  State<RecomMangaPage> createState() => _RecomMangaPageState();
}

class _RecomMangaPageState extends State<RecomMangaPage> {
  EasyRefreshController controller = EasyRefreshController(
    controlFinishLoad: true,
    controlFinishRefresh: true,
  );
  late LightingStore _store;

  @override
  void initState() {
    _store = LightingStore(
      ApiSource(futureGet: () => apiClient.getMangaRecommend()),
    );
    _store.easyRefreshController = controller;
    _store.fetch();
    super.initState();
  }

  @override
  void dispose() {
    _store.easyRefreshController = null;
    controller.dispose();
    _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        forceMaterialTransparency: inSettingsNavigation(context),
        leading: settingsBackButton(context),
        title: Text(I18n.of(context).manga),
      ),
      extendBody: true,
      extendBodyBehindAppBar: true,
      body: Observer(
        builder: (_) {
          return EasyRefresh(
            controller: controller,
            onLoad: _store.fetchNext,
            onRefresh: () => _store.fetch(),
            child: Container(
              child: _store.iStores.isEmpty
                  ? Center(
                      child: _store.refreshing
                          ? const Apple.CupertinoActivityIndicator()
                          : _store.errorMessage != null
                          ? TextButton(
                              onPressed: _store.fetch,
                              child: Text(
                                I18n.of(context).loading_failed_retry_message,
                              ),
                            )
                          : Text(I18n.of(context).no_result),
                    )
                  : ListView.builder(
                      itemBuilder: (context, index) {
                        final illust = _store.iStores[index].illusts;
                        return Card(
                          child: GestureDetector(behavior: HitTestBehavior.opaque, 
                            onTap: () {
                              Leader.push(
                                context,
                                IllustLightingPage(id: illust.id),
                              );
                            },
                            child: PixivImage(illust!.imageUrls.medium),
                          ),
                        );
                      },
                      itemCount: _store.iStores.length,
                    ),
            ),
          );
        },
      ),
    );
  }
}
