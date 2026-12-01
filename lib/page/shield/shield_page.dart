import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/bridge/settings_form.dart';
import 'package:pixez/component/confirm_action.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/component/apple_controls.dart';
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

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/ban_illust_id.dart';
import 'package:pixez/models/ban_tag.dart';
import 'package:pixez/models/ban_user_id.dart';
import 'package:pixez/models/show_ai_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/shield/user_show_ai_setting.dart';
import 'package:pixez/utils/haptic_util.dart';

class ShieldPage extends StatefulWidget {
  const ShieldPage({super.key, this.nativeForm = false});
  final bool nativeForm;
  @override
  _ShieldPageState createState() => _ShieldPageState();
}

class _ShieldPageState extends State<ShieldPage> {
  @override
  void initState() {
    muteStore.fetchBanAI();
    muteStore.fetchBanIllusts();
    muteStore.fetchBanUserIds();
    muteStore.fetchBanComments();
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) {
        final sortedBanTags = muteStore.banTags.toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
        if (widget.nativeForm) {
          final strings = I18n.of(context);
          return SettingsForm('shield', strings.shielding_settings, [
            SettingsGroup('', [
              SettingsRow('ai', strings.ai_work_display_settings, symbol: 'sparkles', change: (_) => _openAI(context)),
              SettingsRow('hideAI', strings.make_works_with_ai_generated_flags_invisible,
                kind: 'toggle', value: muteStore.banAIIllust, change: (v) {
                  HapticUtil.light();
                  muteStore.changeBanAI(v as bool);
                }),
            ]),
            SettingsGroup(strings.tag, [
              SettingsRow('add', strings.input, kind: 'prompt', symbol: 'plus', detail: strings.input_regexp_hint,
                options: [strings.ok, strings.cancel, "regex example: r'pattern'"], change: (v) {
                  if (v is String && v.isNotEmpty) muteStore.insertBanTag(BanTagPersist(name: v, translateName: ''));
                }),
              for (final tag in sortedBanTags)
                SettingsRow('tag-${tag.id}', tag.name, kind: 'copyable', options: [strings.copy],
                  change: (_) async { await deleteTag(context, tag); }),
            ]),
            SettingsGroup(strings.painter, [for (final user in muteStore.banUserIds)
              SettingsRow('user-${user.id}', user.name ?? user.userId ?? '', change: (_) async { await _deleteUserIdTag(context, user); })]),
            SettingsGroup(strings.illust, [for (final work in muteStore.banillusts)
              SettingsRow('work-${work.id}', work.name, change: (_) async { await _deleteIllust(context, work); })]),
          ]);
        }
        return Scaffold(
          appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context), title: Text(I18n.of(context).shielding_settings)),
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                SettingsSection(
                  margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Column(
                    children: [
                      ListTile(
                        leading: Icon(Apple.CupertinoIcons.sparkles),
                        title: Text(I18n.of(context).ai_work_display_settings),
                        trailing: Icon(Apple.CupertinoIcons.chevron_right),
                        onTap: () => _openAI(context),
                      ),
                      glassSwitchTile(SwitchListTile(
                        secondary: Icon(Apple.CupertinoIcons.eye_slash),
                        title: Text(
                          I18n.of(
                            context,
                          ).make_works_with_ai_generated_flags_invisible,
                        ),
                        value: muteStore.banAIIllust,
                        onChanged: (v) {
                          HapticUtil.light();
                          muteStore.changeBanAI(v);
                        },
                      )),
                    ],
                  ),
                ),
                _buildBanSection(
                  context,
                  title: I18n.of(context).tag,
                  icon: Apple.CupertinoIcons.tag,
                  onAdd: () => _showBanTagAddDialog(context),
                  children: sortedBanTags
                      .map(
                        (f) => GestureDetector(
                          onLongPress: () {
                            HapticUtil.heavy();
                            Clipboard.setData(ClipboardData(text: f.name));
                            NativeFeedback.showText(
                              text: I18n.of(context).copied_to_clipboard,
                            );
                          },
                          child: ActionChip(
                            onPressed: () => deleteTag(context, f),
                            label: Text(f.name),
                          ),
                        ),
                      )
                      .toList(),
                ),
                _buildBanSection(
                  context,
                  title: I18n.of(context).painter,
                  icon: Apple.CupertinoIcons.person,
                  children: muteStore.banUserIds
                      .map(
                        (f) => ActionChip(
                          onPressed: () => _deleteUserIdTag(context, f),
                          label: Text(f.name ?? ""),
                        ),
                      )
                      .toList(),
                ),
                _buildBanSection(
                  context,
                  title: I18n.of(context).illust,
                  icon: Apple.CupertinoIcons.photo,
                  children: muteStore.banillusts
                      .map(
                        (f) => ActionChip(
                          onPressed: () => _deleteIllust(context, f),
                          label: Text(f.name),
                        ),
                      )
                      .toList(),
                ),
                Container(height: MediaQuery.of(context).padding.bottom + 20),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openAI(BuildContext context) async {
                          try {
                            NativeFeedback.showLoading();
                            Response response = await apiClient
                                .getUserAISettings();
                            var showAIResponse = ShowAIResponse.fromJson(
                              response.data,
                            );
                            pushSetting(
                              context,
                              UserShowAISetting(showAI: showAIResponse.showAI),
                            );
                          } catch (e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(I18n.of(context).loading_failed_retry_message)));
                          } finally {
                            NativeFeedback.closeAllLoading();
                          }
  }

  Widget _buildBanSection(
    BuildContext context, {
    required String title,
    required IconData icon,
    required List<Widget> children,
    VoidCallback? onAdd,
  }) {
    return SettingsSection(
      margin: const EdgeInsets.fromLTRB(8, 16, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            trailing: onAdd == null
                ? null
                : IconButton(onPressed: onAdd, icon: Icon(Apple.CupertinoIcons.add)),
          ),
          if (children.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Wrap(spacing: 8.0, runSpacing: 8.0, children: children),
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future deleteTag(BuildContext context, BanTagPersist f) async {
    final strings = I18n.of(context);
    if (await confirmAction(context, title: strings.delete, message: f.name, action: strings.delete, destructive: true)) {
      muteStore.deleteBanTag(f.id!);
    }
  }

  _showBanTagAddDialog(BuildContext context) async {
    final strings = I18n.of(context);
    final result = await requestText(context, title: strings.input,
      hint: strings.input_regexp_hint, message: "regex example: r'pattern'");
    if (result != null && result.isNotEmpty) {
      muteStore.insertBanTag(BanTagPersist(name: result, translateName: ""));
    }
  }

  Future _deleteIllust(BuildContext context, BanIllustIdPersist f) async {
    final strings = I18n.of(context);
    if (await confirmAction(context, title: strings.delete, message: f.name, action: strings.delete, destructive: true)) {
      muteStore.deleteBanIllusts(f.id!);
    }
  }

  Future _deleteUserIdTag(BuildContext context, BanUserIdPersist f) async {
    final strings = I18n.of(context);
    if (await confirmAction(context, title: strings.delete, message: f.name ?? f.userId, action: strings.delete, destructive: true)) {
      muteStore.deleteBanUserId(f.id!);
    }
  }
}
