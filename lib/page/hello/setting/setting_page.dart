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

import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/bridge/native_artwork_detail_bridge.dart';
import 'package:pixez/bridge/settings_form.dart';
import 'package:pixez/component/confirm_action.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/updater.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/models/board_info.dart';
import 'package:pixez/models/glance_illust_persist.dart';
import 'package:pixez/network/network_mode.dart';
import 'package:pixez/page/about/about_page.dart';
import 'package:pixez/page/account/select/account_select_page.dart';
import 'package:pixez/page/hello/setting/data_export_page.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/novel/novel_rail.dart';
import 'package:pixez/page/shield/shield_page.dart';
import 'package:pixez/page/theme/theme_page.dart';

class SettingPage extends StatefulWidget {
  const SettingPage({
    Key? key,
    this.transparentMenu = false,
    this.nativeHome = true,
  }) : super(key: key);

  final bool transparentMenu, nativeHome;

  @override
  SettingPageState createState() => SettingPageState();
}

class SettingPageState extends State<SettingPage> {
  bool hideEmail = true;
  bool _needBoardSection = false;
  List<BoardInfo> _boardList = [];

  bool get _effectiveHasNewVersion =>
      Updater.result == Result.yes &&
      Updater.latestVersion != userSetting.ignoreUpdateVersion;

  @override
  void initState() {
    super.initState();
    fetchBoard();
  }

  void showPreferences() {
    const MethodChannel('pixez/settings').invokeMethod<void>('preferences');
  }

  @override
  Widget build(BuildContext context) {
    final s = I18n.of(context);
    return Stack(children: [
      Observer(builder: (_) => _nativeMenu(context)),
      SettingsForm('history', s.history_record, const []),
      SettingsForm('jobs', s.task_progress, const []),
      SettingsForm('board', s.bulletin_board, const []),
      Observer(builder: (_) => _nativeTagsForm(context)),
      Observer(builder: (_) => _nativeNetworkForm(context)),
      Observer(builder: (_) => _nativeCopyTextForm(context)),
      const SettingQualityPage(nativeForm: true),
      const ThemePage(nativeForm: true),
      const DataExportPage(nativeForm: true),
      const ShieldPage(nativeForm: true),
      AboutPage(nativeForm: true, newVersion: _effectiveHasNewVersion),
    ]);
  }

  Widget _nativeMenu(BuildContext context) {
    final s = I18n.of(context);
    final account = accountStore.now;
    return SettingsForm('more', s.more, [
      if (account != null)
        SettingsGroup('', [
          SettingsRow(
            'profile',
            account.name,
            kind: 'profile',
            detail: account.mailAddress.isEmpty
                ? null
                : (hideEmail ? account.hiddenEmail() : account.mailAddress),
            value: hideEmail,
            change: (v) {
              if (v == 'toggleEmail') {
                setState(() => hideEmail = !hideEmail);
              } else {
                const MethodChannel('pixez/rootShell')
                    .invokeMethod<void>('openUserProfile', int.parse(account.userId));
              }
            },
          ),
          SettingsRow(
            'accounts',
            s.account_change,
            symbol: 'arrow.left.arrow.right',
            change: (_) async {
              await AccountSelectPage.show(context);
              if (mounted) setState(() => hideEmail = true);
            },
          ),
        ]),
      SettingsGroup(s.my, [
        SettingsRow('history', s.history_record, symbol: 'clock', target: 'history'),
        SettingsRow('tags', s.favorited_tag, symbol: 'bookmark', target: 'tags'),
        SettingsRow('jobs', s.task_progress, symbol: 'tray.and.arrow.down', target: 'jobs'),
      ]),
      SettingsGroup(s.setting, [
        SettingsRow('quality', s.quality_setting, symbol: 'slider.horizontal.3', target: 'quality'),
        SettingsRow('theme', s.theme, symbol: 'paintbrush', target: 'theme'),
      ]),
      SettingsGroup(s.app_data, [
        SettingsRow('shield', s.shielding_settings, symbol: 'nosign', target: 'shield'),
        SettingsRow('data', s.app_data, symbol: 'folder', target: 'data'),
      ]),
      SettingsGroup('${s.manga} / ${s.novel}', [
        SettingsRow(
          'manga',
          s.manga,
          symbol: 'book',
          change: (_) => NativeArtworkDetailBridge.openMangaFeed(),
        ),
        SettingsRow(
          'novel',
          s.novel,
          symbol: 'text.book.closed',
          change: (_) {
            Navigator.of(context, rootNavigator: true)
                .pushReplacement(MaterialPageRoute(builder: (_) => NovelRail()));
          },
        ),
      ]),
      SettingsGroup(s.about, [
        SettingsRow(
          'about',
          s.about,
          detail: _effectiveHasNewVersion ? s.new_version_update_information : null,
          symbol: 'info.circle',
          target: 'about',
        ),
        if (_needBoardSection)
          SettingsRow('board', s.bulletin_board, symbol: 'doc.text', target: 'board'),
        if (account != null)
          SettingsRow(
            'logout',
            s.logout,
            kind: 'destructive',
            symbol: 'rectangle.portrait.and.arrow.right',
            change: (_) async {
              await _showLogoutDialog(context);
            },
          )
        else
          SettingsRow(
            'login',
            s.login,
            symbol: 'person.crop.circle',
            change: (_) => NativeArtworkDetailBridge.openLogin(),
          ),
      ]),
    ]);
  }

  Widget _nativeTagsForm(BuildContext context) {
    final s = I18n.of(context);
    final tags = bookTagStore.bookTagList;
    return SettingsForm('tags', s.favorited_tag, [
      if (tags.isEmpty)
        SettingsGroup('', [
          SettingsRow('empty', s.no_more_data, kind: 'text', symbol: 'bookmark'),
        ])
      else
        SettingsGroup('', [
          for (final tag in tags)
            SettingsRow(
              'tag_$tag',
              '#$tag',
              symbol: 'number',
              change: (_) => NativeArtworkDetailBridge.openSearchResult(word: tag),
            ),
        ]),
    ]);
  }

  String _networkModeLabel(BuildContext context, NetworkMode mode) {
    final s = I18n.of(context);
    return switch (mode) {
      NetworkMode.compat => s.network_mode_compat,
      NetworkMode.ech => s.network_mode_ech,
      NetworkMode.standard => s.network_mode_standard,
    };
  }

  Widget _nativeNetworkForm(BuildContext context) {
    final s = I18n.of(context);
    final modes = NetworkMode.selectableValues;
    final oauthMode = userSetting.oauthNetworkMode;
    final apiMode = userSetting.networkMode;
    final picSource = userSetting.pictureSource ?? ImageHost;
    return SettingsForm('network', s.network, [
      SettingsGroup(s.network_mode_oauth, [
        for (final mode in modes)
          SettingsRow(
            'oauth_${mode.name}',
            _networkModeLabel(context, mode),
            kind: 'check',
            value: oauthMode == mode,
            change: (_) => userSetting.setOAuthNetworkMode(mode),
          ),
      ]),
      SettingsGroup(s.network_mode_api_service, [
        for (final mode in modes)
          SettingsRow(
            'api_${mode.name}',
            _networkModeLabel(context, mode),
            kind: 'check',
            value: apiMode == mode,
            change: (_) => userSetting.setNetworkMode(mode),
          ),
      ]),
      if (apiMode.allowsImageSource)
        SettingsGroup(s.image_site, [
          SettingsRow(
            'host_default',
            '${s.default_title} ($ImageHost)',
            kind: 'check',
            value: picSource == ImageHost,
            change: (_) async {
              await userSetting.setPictureSource(ImageHost);
              splashStore.setHost(ImageHost);
            },
          ),
          SettingsRow(
            'host_cat',
            ImageCatHost,
            kind: 'check',
            value: picSource == ImageCatHost,
            change: (_) async {
              await userSetting.setPictureSource(ImageCatHost);
              splashStore.setHost(ImageCatHost);
            },
          ),
          SettingsRow(
            'host_custom',
            s.custom_host,
            kind: 'prompt',
            detail: (picSource != ImageHost && picSource != ImageCatHost) ? picSource : null,
            value: picSource,
            change: (v) async {
              final host = v?.toString().trim() ?? '';
              if (host.isEmpty) return;
              await userSetting.setPictureSource(host);
              splashStore.setHost(host);
            },
          ),
        ]),
    ]);
  }

  Widget _nativeCopyTextForm(BuildContext context) {
    final s = I18n.of(context);
    const defaultFormat = 'title:{title}\npainter:{user_name}\nillust id:{illust_id}';
    final currentText = userSetting.copyInfoText ?? defaultFormat;
    const tokens = [
      '{illust_id}',
      '{title}',
      '{user_id}',
      '{user_name}',
      '{url}',
      '{tags}',
    ];
    return SettingsForm('copy_text', s.share_info_format, [
      SettingsGroup(s.share_info_format, [
        SettingsRow(
          'format_input',
          s.share_info_format,
          kind: 'multilineText',
          value: currentText,
          change: (v) async {
            if (v is String) {
              await userSetting.setCopyInfoText(v);
            }
          },
        ),
        SettingsRow(
          'insert_tokens',
          '',
          kind: 'tokens',
          options: tokens,
          change: (v) async {
            if (v is String) {
              final next = currentText.isEmpty ? v : '$currentText\n$v';
              await userSetting.setCopyInfoText(next);
            }
          },
        ),
      ]),
      SettingsGroup('', [
        SettingsRow(
          'reset_default',
          s.default_title,
          symbol: 'arrow.counterclockwise',
          change: (_) => userSetting.setCopyInfoText(defaultFormat),
        ),
      ]),
    ]);
  }

  Future _showLogoutDialog(BuildContext context) async {
    final strings = I18n.of(context);
    if (await confirmAction(
      context,
      title: strings.logout,
      action: strings.logout,
      message: strings.logout_message,
      destructive: true,
    )) {
      accountStore.deleteAll();
    }
  }

  Future<void> cleanGlanceData() => GlanceIllustPersistProvider.clearCache();

  Future<void> fetchBoard() async {
    try {
      if (BoardInfo.boardDataLoaded) {
        if (mounted) {
          setState(() {
            _boardList = BoardInfo.boardList;
            _needBoardSection = _boardList.isNotEmpty;
          });
        }
        return;
      }
      final list = await BoardInfo.load();
      if (mounted) {
        setState(() {
          BoardInfo.boardDataLoaded = true;
          _boardList = list;
          _needBoardSection = _boardList.isNotEmpty;
        });
      }
    } catch (_) {}
  }
}
