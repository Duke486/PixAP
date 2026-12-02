import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/native_artwork_detail_bridge.dart';
import 'package:pixez/bridge/settings_form.dart';
import 'package:pixez/component/confirm_action.dart';
import 'package:pixez/component/settings_navigation.dart';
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

import 'package:pixez/component/ipad_surface.dart';
import 'dart:io';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute, CupertinoIcons, CupertinoColors, CupertinoListSection;
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/new_version_chip.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/network/network_mode.dart';
import 'package:pixez/er/updater.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/models/board_info.dart';
import 'package:pixez/models/glance_illust_persist.dart';
import 'package:pixez/models/illust_persist.dart';
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/about/about_page.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/page/account/select/account_select_page.dart';
import 'package:pixez/page/board/board_page.dart';
import 'package:pixez/page/book/tag/book_tag_page.dart';
import 'package:pixez/page/hello/recom/recom_manga_page.dart';
import 'package:pixez/page/hello/setting/data_export_page.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/history/history_page.dart';
import 'package:pixez/page/login/login_page.dart';
import 'package:pixez/page/novel/history/novel_history_page.dart';
import 'package:pixez/page/novel/novel_rail.dart';
import 'package:pixez/page/shield/shield_page.dart';
import 'package:pixez/page/task/job_page.dart';
import 'package:pixez/page/theme/theme_page.dart';

class SettingPage extends StatefulWidget {
  const SettingPage({Key? key, this.transparentMenu = false, this.nativeHome = false}) : super(key: key);

  final bool transparentMenu, nativeHome;

  @override
  SettingPageState createState() => SettingPageState();
}

class SettingPageState extends State<SettingPage> {
  @override
  void initState() {
    super.initState();
    initMethod();
    fetchBoard();
  }

  bool hideEmail = true;

  bool get _effectiveHasNewVersion =>
      Updater.result == Result.yes &&
      Updater.latestVersion != userSetting.ignoreUpdateVersion;

  initMethod() async {
    if (!Platform.isMacOS) return;
    if (Updater.result != Result.timeout) return;
    await Updater.check();
    if (mounted) setState(() {});
  }

  var _detail = GlobalKey<NavigatorState>();
  Widget _selected = SettingQualityPage();

  bool _authenticatingHistory = false;
  bool _historyUnlocked = false;
  List<IllustPersist> _padHistory = [];
  List<TaskPersist> _padJobs = [];
  int _padJobFilter = 0;

  Future<void> _loadPadHistory(BuildContext context) async {
    if (_authenticatingHistory) return;
    if (!_historyUnlocked && Platform.isIOS) {
      _authenticatingHistory = true;
      bool authenticated = false;
      try {
        authenticated = await const MethodChannel('pixez/historyPrivacy')
            .invokeMethod<bool>('authenticate', I18n.of(context).history_record) ?? false;
      } on PlatformException {
      } on MissingPluginException {
      } finally {
        _authenticatingHistory = false;
      }
      if (!mounted || !authenticated) return;
      _historyUnlocked = true;
    }
    final provider = IllustPersistProvider();
    await provider.open();
    final items = await provider.getAllAccount();
    if (mounted) {
      setState(() => _padHistory = items.reversed.toList());
    }
  }

  Future<void> _loadPadJobs() async {
    final provider = TaskPersistProvider();
    await provider.open();
    final status = switch (_padJobFilter) {
      1 => 1,
      2 => 2,
      3 => 3,
      _ => 10,
    };
    final items = await provider.getDownloadTask(0, status, false);
    if (mounted) {
      setState(() => _padJobs = items);
    }
  }

  void showPreferences() {
    if (widget.nativeHome && Platform.isIOS) {
      const MethodChannel('pixez/settings').invokeMethod<void>('preferences');
    } else if (_detail.currentState != null) { _select(SettingQualityPage()); }
  }

  Future<void> _openHistory(BuildContext context) async {
    if (_authenticatingHistory) return;
    if (Platform.isIOS) {
      _authenticatingHistory = true;
      bool authenticated = false;
      try {
        authenticated = await const MethodChannel('pixez/historyPrivacy')
            .invokeMethod<bool>('authenticate', I18n.of(context).history_record) ?? false;
      } on PlatformException {
        // Fail closed if Face ID is unavailable or the system rejects the prompt.
      } on MissingPluginException {
        // The platform must provide authentication before the history opens.
      } finally {
        _authenticatingHistory = false;
      }
      if (!context.mounted) return;
      if (!authenticated) return;
    }
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    await _open(context, Constants.type == 0 ? const HistoryPage() : NovelHistory());
  }

  void _select(Widget page) {
    setState(() {
      _selected = page;
      _detail = GlobalKey<NavigatorState>();
    });
  }

  Future<void> _open(BuildContext context, Widget page) async {
    if (Platform.isIOS) {
      if (page is ResultPage) {
        await NativeArtworkDetailBridge.openSearchResult(
          word: page.word,
          translatedName: page.translatedName,
        );
        return;
      }
      if (page is LoginPage) {
        await NativeArtworkDetailBridge.openLogin();
        return;
      }
    }
    if (_detail.currentState == null) {
      await pushSetting(context, page);
    } else {
      _select(page);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.nativeHome && Platform.isIOS) {
      return Stack(children: [
        Observer(builder: (_) => _nativeMenu(context)),
        _nativeHistoryForm(context),
        Observer(builder: (_) => _nativeTagsForm(context)),
        _nativeJobsForm(context),
        Observer(builder: (_) => _nativeNetworkForm(context)),
        Observer(builder: (_) => _nativeCopyTextForm(context)),
        const SettingQualityPage(nativeForm: true),
        const ThemePage(nativeForm: true),
        const DataExportPage(nativeForm: true),
        const ShieldPage(nativeForm: true),
        AboutPage(nativeForm: true, newVersion: _effectiveHasNewVersion),
      ]);
    }
    return LayoutBuilder(builder: (context, box) {
      if (!usesAppleControls(context) || isIPhone) return _menu(context);
      final pane = Navigator(
        key: _detail,
        onGenerateInitialRoutes: (_, _) => [
          CupertinoPageRoute<void>(builder: (_) => _selected),
        ],
      );
      if (box.maxWidth < 520) return _menu(context);
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: (box.maxWidth * .30).clamp(196.0, 350.0).toDouble(), child: _menu(context)),
        const VerticalDivider(width: 1),
        Expanded(child: pane),
      ]);
    });
  }

  Widget _nativeMenu(BuildContext context) {
    final s = I18n.of(context);
    final account = accountStore.now;
    SettingsRow open(String id, String title, String symbol, Widget Function() page) =>
        SettingsRow(id, title, symbol: symbol, change: (_) => _open(context, page()));
    return SettingsForm('more', s.more, [
      if (account != null) SettingsGroup('', [
        SettingsRow('profile', account.name, kind: 'profile',
          detail: account.mailAddress.isEmpty ? null : (hideEmail ? account.hiddenEmail() : account.mailAddress),
          value: hideEmail, change: (v) {
            if (v == 'toggleEmail') {
              setState(() => hideEmail = !hideEmail);
            } else {
              const MethodChannel('pixez/rootShell')
                  .invokeMethod<void>('openUserProfile', int.parse(account.userId));
            }
          }),
        SettingsRow('accounts', s.account_change, symbol: 'arrow.left.arrow.right', change: (_) async {
          await AccountSelectPage.show(context);
          if (mounted) setState(() => hideEmail = true);
        }),
      ]),
      SettingsGroup(s.my, [
        Platform.isIOS
            ? SettingsRow('history', s.history_record, symbol: 'clock', target: 'history')
            : (usesIPadLayout(context)
                ? SettingsRow('history', s.history_record, symbol: 'clock', target: 'history',
                    change: (_) => _loadPadHistory(context))
                : SettingsRow('history', s.history_record, symbol: 'clock',
                    change: (_) => _openHistory(context))),
        usesIPadLayout(context)
            ? SettingsRow('tags', s.favorited_tag, symbol: 'bookmark', target: 'tags')
            : open('tags', s.favorited_tag, 'bookmark', () => BookTagPage()),
        usesIPadLayout(context)
            ? SettingsRow('jobs', s.task_progress, symbol: 'tray.and.arrow.down', target: 'jobs',
                change: (_) => _loadPadJobs())
            : open('jobs', s.task_progress, 'tray.and.arrow.down', () => JobPage()),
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
        open('manga', s.manga, 'book', () => RecomMangaPage()),
        SettingsRow('novel', s.novel, symbol: 'text.book.closed', change: (_) {
          Navigator.of(context, rootNavigator: true).pushReplacement(MaterialPageRoute(builder: (_) => NovelRail()));
        }),
      ]),
      SettingsGroup(s.about, [
        SettingsRow('about', s.about, detail: _effectiveHasNewVersion ? s.new_version_update_information : null,
          symbol: 'info.circle', target: 'about'),
        if (_needBoardSection) open('board', s.bulletin_board, 'doc.text', () => BoardPage(boardList: _boardList)),
        if (account != null) SettingsRow('logout', s.logout, kind: 'destructive', symbol: 'rectangle.portrait.and.arrow.right',
          change: (_) async { await _showLogoutDialog(context); })
        else open('login', s.login, 'person.crop.circle', () => LoginPage()),
      ]),
    ]);
  }

  Widget _nativeHistoryForm(BuildContext context) {
    final s = I18n.of(context);
    return SettingsForm('history', s.history_record, [
      if (!_historyUnlocked)
        SettingsGroup('', [
          SettingsRow('unlock', s.history_record, symbol: 'faceid',
            detail: s.ok, change: (_) => _loadPadHistory(context)),
        ])
      else if (_padHistory.isEmpty)
        SettingsGroup('', [
          SettingsRow('empty', s.no_more_data, kind: 'text', symbol: 'clock'),
        ])
      else
        SettingsGroup('', [
          for (final item in _padHistory.take(80))
            SettingsRow(
              'h_${item.illustId}',
              item.title?.isNotEmpty == true ? item.title! : '#${item.illustId}',
              detail: item.userName ?? '',
              symbol: 'photo',
              change: (_) => Platform.isIOS
                  ? NativeArtworkDetailBridge.openSingleArtworkById(
                      item.illustId,
                      title: item.title ?? '',
                      authorName: item.userName ?? '',
                      authorId: item.userId,
                      previewUrl: item.pictureUrl,
                    )
                  : _open(context, IllustLightingPage(id: item.illustId)),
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
              change: (_) => _open(context, ResultPage(word: tag)),
            ),
        ]),
    ]);
  }

  Widget _nativeJobsForm(BuildContext context) {
    final s = I18n.of(context);
    return SettingsForm('jobs', s.task_progress, [
      SettingsGroup('', [
        SettingsRow(
          'filter',
          '',
          kind: 'segments',
          options: [s.all, s.running, s.complete, s.failed],
          value: _padJobFilter,
          change: (v) {
            if (v is int) {
              setState(() => _padJobFilter = v);
              _loadPadJobs();
            }
          },
        ),
      ]),
      if (_padJobs.isEmpty)
        SettingsGroup('', [
          SettingsRow('empty', s.no_more_data, kind: 'text', symbol: 'tray.and.arrow.down'),
        ])
      else
        SettingsGroup('', [
          for (final task in _padJobs.take(80))
            SettingsRow(
              'job_${task.id ?? task.illustId}_${task.fileName}',
              task.title.isEmpty ? task.fileName : task.title,
              detail: task.userName,
              symbol: task.status == 2 ? 'checkmark.circle' : (task.status == 3 ? 'exclamationmark.circle' : 'arrow.down.circle'),
              change: (_) => Platform.isIOS
                  ? NativeArtworkDetailBridge.openSingleArtworkById(
                      task.illustId,
                      title: task.title,
                      authorName: task.userName,
                    )
                  : _open(context, IllustLightingPage(id: task.illustId)),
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
            detail: picSource,
            value: picSource,
            options: [s.ok, s.cancel],
            change: (v) async {
              if (v is String && v.trim().isNotEmpty && !v.trim().contains(' ')) {
                final host = v.trim();
                await userSetting.setPictureSource(host);
                splashStore.setHost(host);
              }
            },
          ),
        ]),
    ]);
  }

  Widget _nativeCopyTextForm(BuildContext context) {
    final s = I18n.of(context);
    const defaultFormat = 'title:{title}\npainter:{user_name}\nillust id:{illust_id}';
    final currentText = userSetting.copyInfoText;
    const tokens = [
      '{title}',
      '{illust_id}',
      '{user_name}',
      '{user_id}',
      '{tags}',
      'https://www.pixiv.net/artworks/{illust_id}',
      'https://www.pixiv.net/users/{user_id}',
    ];
    return SettingsForm('copy_text', s.share_info_format, [
      SettingsGroup(s.share_info_format, [
        SettingsRow(
          'format_editor',
          '',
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

  Widget _menu(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.transparentMenu ? Colors.transparent : null,
      body: SafeArea(
        bottom: !isIPhone,
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.fromLTRB(8, 8, 8, 8 + (isIPhone ? MediaQuery.paddingOf(context).bottom : 0)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(padding: const EdgeInsets.fromLTRB(8, 8, 8, 14),
                  child: Text(I18n.of(context).more, style: Theme.of(context).textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.bold))),
                Observer(builder: (context) {
                  if (accountStore.now != null)
                    return SingleChildScrollView(
                      child: Column(
                        children: <Widget>[
                          Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: IPadSurface(glassFillOpacity: .16, child: Material(
                              type: MaterialType.transparency, clipBehavior: Clip.antiAlias,
                              child: GestureDetector(behavior: HitTestBehavior.opaque, 
                              onTap: () {
                                _open(context, UsersPage(id: int.parse(accountStore.now!.userId)));
                              },
                              child: Padding(padding: const EdgeInsets.all(12), child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  PainterAvatar(
                                    url: accountStore.now!.userImage,
                                    id: int.parse(accountStore.now!.userId),
                                  ),
                                  Expanded(child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8.0),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.max,
                                      mainAxisAlignment:
                                          MainAxisAlignment.start,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 8.0),
                                          child: Text(accountStore.now!.name,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium),
                                        ),
                                        if (accountStore
                                            .now!.mailAddress.isNotEmpty)
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              Flexible(child: Text(
                                                hideEmail
                                                    ? accountStore.now!
                                                        .hiddenEmail()
                                                    : accountStore
                                                        .now!.mailAddress,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall, overflow: TextOverflow.ellipsis, maxLines: 1,
                                              )),
                                              SizedBox(
                                                width: 6,
                                              ),
                                              IconButton(
                                                tooltip: hideEmail ? I18n.of(context).reveal : I18n.of(context).hide,
                                                icon: Icon(hideEmail ? CupertinoIcons.eye : CupertinoIcons.eye_slash, size: 19),
                                                onPressed: () => setState(() => hideEmail = !hideEmail),
                                              ),
                                            ],
                                          )
                                      ],
                                    ),
                                  )),
                                  const Icon(CupertinoIcons.chevron_right, size: 16),
                                ],
                              ))),
                            )),
                          ),
                          ListTile(
                            leading: const Icon(CupertinoIcons.arrow_right_arrow_left),
                            title: Text(I18n.of(context).account_change),
                            trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
                            onTap: () async {
                              await AccountSelectPage.show(context);
                              if (mounted) setState(() => hideEmail = true);
                            },
                          )
                        ],
                      ),
                    );
                  return Container();
                }),
                _group(context, I18n.of(context).my, [
                    ListTile(
                      leading: Icon(CupertinoIcons.clock),
                      title: Text(I18n.of(context).history_record),
                      onTap: () => _openHistory(context),
                    ),
                    ListTile(
                      leading: Icon(CupertinoIcons.bookmark),
                      title: Text(I18n.of(context).favorited_tag),
                      onTap: () =>
                          _open(context, BookTagPage()),
                    ),
                    ListTile(
                      leading: Icon(CupertinoIcons.tray_arrow_down),
                      title: Text(I18n.of(context).task_progress),
                      onTap: () => _open(context, JobPage()),
                    ),
                ]),
                _group(context, I18n.of(context).setting, [
                    ListTile(
                      leading: Icon(CupertinoIcons.slider_horizontal_3),
                      title: Text(I18n.of(context).quality_setting),
                      onTap: () {
                        if (_detail.currentState != null) {
                          showPreferences();
                        } else {
                          pushSetting(context, SettingQualityPage());
                        }
                      },
                    ),
                    ListTile(
                      leading: const Icon(CupertinoIcons.paintbrush),
                      title: Text(I18n.of(context).theme),
                      onTap: () => _open(context, ThemePage()),
                    ),
                    ListTile(
                      leading: Icon(CupertinoIcons.nosign),
                      title: Text(I18n.of(context).shielding_settings),
                      onTap: () => _open(context, ShieldPage()),
                    ),
                    ListTile(
                      onTap: () => _open(context, DataExportPage()),
                      title: Text(I18n.of(context).app_data),
                      leading: Icon(CupertinoIcons.folder),
                    ),
                ]),
                _group(context, I18n.of(context).manga + ' / ' + I18n.of(context).novel, [
                    ListTile(
                      leading: Icon(CupertinoIcons.book),
                      title: Text(I18n.of(context).manga),
                      onTap: () => _open(context, RecomMangaPage()),
                    ),
                    ListTile(
                      leading: Icon(CupertinoIcons.bookmark),
                      title: Text(I18n.of(context).novel),
                      onTap: () => Navigator.of(context, rootNavigator: true)
                          .pushReplacement(MaterialPageRoute(
                              builder: (context) => NovelRail())),
                    ),
                ]),
                _group(context, I18n.of(context).more, [
                    ListTile(
                      leading: Icon(CupertinoIcons.info_circle),
                      title: Text(I18n.of(context).about),
                      onTap: () => _open(context,
                        AboutPage(newVersion: _effectiveHasNewVersion),
                      ),
                      trailing: Observer(
                        builder: (context) {
                          return Visibility(
                            child: NewVersionChip(),
                            visible: _effectiveHasNewVersion,
                          );
                        },
                      ),
                    ),
                    if (_needBoardSection)
                      ListTile(
                        leading: Icon(Apple.CupertinoIcons.doc_text),
                        title: Text(I18n.of(context).bulletin_board),
                        onTap: () => _open(context,
                            BoardPage(
                              boardList: _boardList,
                            )),
                      ),
                    Observer(builder: (context) {
                      if (accountStore.now != null)
                        return ListTile(
                          textColor: CupertinoColors.systemRed, iconColor: CupertinoColors.systemRed,
                          leading: const Icon(CupertinoIcons.square_arrow_left),
                          title: Text(I18n.of(context).logout),
                          onTap: () => _showLogoutDialog(context),
                        );
                      else
                        return ListTile(
                          leading: Icon(Apple.CupertinoIcons.back),
                          title: Text(I18n.of(context).login),
                          onTap: () => _open(context, LoginPage()),
                        );
                    })
                  ],
                )
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _group(BuildContext context, String title, List<Widget> rows) =>
      CupertinoListSection.insetGrouped(
        header: Text(title),
        margin: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 12),
        backgroundColor: Colors.transparent,
        children: [for (final row in rows) Material(type: MaterialType.transparency, child: row)],
      );

  Future _showLogoutDialog(BuildContext context) async {
    final strings = I18n.of(context);
    if (await confirmAction(context, title: strings.logout, action: strings.logout,
        message: strings.logout_message, destructive: true)) {
      accountStore.deleteAll();
    }
  }

  Future<void> cleanGlanceData() => GlanceIllustPersistProvider.clearCache();

  bool _needBoardSection = false;
  List<BoardInfo> _boardList = [];

  fetchBoard() async {
    try {
      if (BoardInfo.boardDataLoaded) {
        setState(() {
          _boardList = BoardInfo.boardList;
          _needBoardSection = _boardList.isNotEmpty;
        });
        return;
      }
      final list = await BoardInfo.load();
      setState(() {
        BoardInfo.boardDataLoaded = true;
        _boardList = list;
        _needBoardSection = _boardList.isNotEmpty;
      });
    } catch (e) {}
  }
}
