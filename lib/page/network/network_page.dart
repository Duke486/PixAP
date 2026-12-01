import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/component/apple_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoListSection;
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/network/network_mode.dart';

class NetworkPage extends StatefulWidget {
  final bool? automaticallyImplyLeading;
  final bool embedded;

  const NetworkPage({
    Key? key,
    this.automaticallyImplyLeading,
    this.embedded = false,
  }) : super(key: key);

  @override
  _NetworkPageState createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  late bool _automaticallyImplyLeading;
  late TextEditingController _textEditingController;

  @override
  void initState() {
    _textEditingController = TextEditingController(
      text: userSetting.pictureSource,
    );
    _automaticallyImplyLeading = widget.automaticallyImplyLeading ?? false;
    super.initState();
  }

  @override
  void dispose() {
    _textEditingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = Observer(
      builder: (_) {
        return ListView(
          padding: widget.embedded ? const EdgeInsets.all(12) : null,
          children: [
            if (widget.embedded || !inSettingsNavigation(context)) Padding(
              padding: const EdgeInsets.all(8.0),
              child: Text(
                I18n.of(context).network,
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.start,
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.0),
              child: Text(
                I18n.of(context).network_tip,
                style: TextStyle(fontSize: 12.0, color: Colors.grey),
                textAlign: TextAlign.start,
              ),
            ),
            const Padding(padding: EdgeInsets.symmetric(vertical: 5.0)),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: _buildNetworkModeSetting(context),
            ),
            Visibility(
              visible: userSetting.networkMode.allowsImageSource,
              child: CupertinoListSection.insetGrouped(
                margin: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 16),
                backgroundColor: Colors.transparent,
                header: Text(I18n.of(context).image_site),
                children: [
                  Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      tileColor: Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context),
                      title: Text('${I18n.of(context).default_title} ($ImageHost)'),
                      trailing: userSetting.pictureSource == ImageHost
                          ? Icon(Apple.CupertinoIcons.check_mark, color: Theme.of(context).colorScheme.primary, size: 18)
                          : null,
                      onTap: () async {
                        userSetting.setPictureSource(ImageHost);
                        splashStore.setHost(ImageHost);
                        splashStore.helloWord = "= w =";
                        splashStore.maybeFetch();
                      },
                    ),
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      tileColor: Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context),
                      title: const Text(ImageCatHost),
                      trailing: userSetting.pictureSource == ImageCatHost
                          ? Icon(Apple.CupertinoIcons.check_mark, color: Theme.of(context).colorScheme.primary, size: 18)
                          : null,
                      onTap: () async {
                        userSetting.setPictureSource(ImageCatHost);
                        splashStore.setHost(ImageCatHost);
                      },
                    ),
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      tileColor: Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context),
                      title: TextField(
                        maxLines: 1,
                        controller: _textEditingController,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText: I18n.of(context).custom_host,
                          suffixIcon: IconButton(
                            onPressed: () async {
                              if (_textEditingController.text.isEmpty) return;
                              if (_textEditingController.text.trim().contains(" ")) {
                                NativeFeedback.showText(text: I18n.of(context).invalid_host);
                                return;
                              }
                              final host = _textEditingController.text.trim();
                              await userSetting.setPictureSource(host);
                              FocusScope.of(context).requestFocus(FocusNode());
                            },
                            icon: Icon(Apple.CupertinoIcons.check_mark, color: Theme.of(context).colorScheme.primary),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
    return widget.embedded ? content : Scaffold(

      appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context), automaticallyImplyLeading: _automaticallyImplyLeading, title: inSettingsNavigation(context) ? Text(I18n.of(context).network) : null),
      body: content,
    );
  }

  Widget _buildNetworkModeSetting(BuildContext context) {
    return SettingsSection(
      child: Column(
        children: [
          ListTile(
            title: Text(I18n.of(context).network_mode),
            subtitle: Text(I18n.of(context).network_mode_restart_may_required),
          ),
          _buildModeGroup(
            context,
            title: I18n.of(context).network_mode_oauth,
            groupValue: userSetting.oauthNetworkMode,
            onChanged: userSetting.setOAuthNetworkMode,
          ),
          Divider(height: 1),
          _buildModeGroup(
            context,
            title: I18n.of(context).network_mode_api_service,
            groupValue: userSetting.networkMode,
            onChanged: userSetting.setNetworkMode,
          ),
        ],
      ),
    );
  }

  Widget _buildModeGroup(
    BuildContext context, {
    required String title,
    required NetworkMode groupValue,
    required Future Function(NetworkMode value) onChanged,
  }) {
    final cardBg = Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    return CupertinoListSection.insetGrouped(
      margin: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
      backgroundColor: Colors.transparent,
      header: Text(title),
      children: [
        for (final mode in NetworkMode.selectableValues)
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              tileColor: cardBg,
              trailing: mode == groupValue
                  ? Icon(Apple.CupertinoIcons.check_mark, color: Theme.of(context).colorScheme.primary, size: 18)
                  : null,
              title: Text(_networkModeTitle(context, mode)),
              onTap: () {
                if (mode != groupValue) onChanged(mode);
              },
            ),
          ),
      ],
    );
  }

  String _networkModeTitle(BuildContext context, NetworkMode mode) {
    switch (mode) {
      case NetworkMode.compat:
        return I18n.of(context).network_mode_compat;
      case NetworkMode.ech:
        return I18n.of(context).network_mode_ech;
      case NetworkMode.standard:
        return I18n.of(context).network_mode_standard;
    }
  }

}
