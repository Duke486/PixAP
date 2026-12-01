import 'package:flutter/cupertino.dart' as Apple;
import 'package:flutter/cupertino.dart' show CupertinoListSection;
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/show_ai_response.dart';
import 'package:pixez/network/api_client.dart';

class UserShowAISetting extends StatefulWidget {
  final bool showAI;

  const UserShowAISetting({Key? key, required this.showAI}) : super(key: key);

  @override
  State<UserShowAISetting> createState() => _UserShowAISettingState();
}

class _UserShowAISettingState extends State<UserShowAISetting> {
  bool _showAI = false;

  @override
  void initState() {
    super.initState();
    setState(() {
      _showAI = widget.showAI;
    });
  }

  _changeShowAI(bool value) async {
    try {
      NativeFeedback.showLoading();
      Response response = await apiClient.postUserAIShowSettings(value);
      var showAIResponse = ShowAIResponse.fromJson(response.data);
      if (mounted) {
        setState(() {
          _showAI = showAIResponse.showAI;
        });
      }
    } catch (e) {
      NativeFeedback.showText(text: I18n.of(context).failed);
    } finally {
      NativeFeedback.closeAllLoading();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Apple.CupertinoColors.systemGroupedBackground.resolveFrom(context),
      appBar: AppBar(
        backgroundColor: Apple.CupertinoColors.systemGroupedBackground.resolveFrom(context),
        forceMaterialTransparency: true,
        leading: settingsBackButton(context),
        title: Text(I18n.of(context).ai_work_display_settings),
      ),
      body: ListView(
        children: [
          CupertinoListSection.insetGrouped(
            backgroundColor: Colors.transparent,
            margin: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 16),
            children: [
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  tileColor: Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context),
                  title: Text(I18n.of(context).show),
                  trailing: !_showAI
                      ? null
                      : Icon(Apple.CupertinoIcons.check_mark, color: Theme.of(context).colorScheme.primary, size: 18),
                  onTap: () {
                    if (!_showAI) _changeShowAI(true);
                  },
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  tileColor: Apple.CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context),
                  title: Text(I18n.of(context).partially_hidden),
                  trailing: _showAI
                      ? null
                      : Icon(Apple.CupertinoIcons.check_mark, color: Theme.of(context).colorScheme.primary, size: 18),
                  onTap: () {
                    if (_showAI) _changeShowAI(false);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
