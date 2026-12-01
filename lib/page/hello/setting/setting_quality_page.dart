import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/settings_form.dart';
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/store/user_setting.dart';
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

import 'dart:async';
import 'package:flutter/cupertino.dart' show CupertinoListSection;
import 'demo_mode.dart';
import 'dart:io';

import 'package:pixez/component/ipad_surface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/app_widget_plugin.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/er/updater.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/hello/setting/copy_text_page.dart';
import 'package:pixez/page/hello/setting/setting_cross_adapter_page.dart';
import 'package:pixez/page/network/network_page.dart';
import 'package:pixez/store/welcome_page_type.dart';
import 'package:pixez/utils/haptic_util.dart';

Widget _flutterPreferenceSwitch(SwitchListTile tile) {
  if (!usesNativeFormControls) return tile;
  return ListTile(title: tile.title, subtitle: tile.subtitle,
    onTap: tile.onChanged == null ? null : () => tile.onChanged!(!tile.value),
    trailing: glassSwitch(Switch(value: tile.value, onChanged: tile.onChanged), label: tile.title is Text ? (tile.title as Text).data : null));
}

class SettingQualityPage extends StatefulWidget {
  const SettingQualityPage({super.key, this.nativeForm = false});
  final bool nativeForm;
  @override
  _SettingQualityPageState createState() => _SettingQualityPageState();
}

class _SettingQualityPageState extends State<SettingQualityPage>
    with TickerProviderStateMixin {
  final _typeList = ["recom", "rank", "follow_illust"];
  int _widgetTypeIndex = -1;

  @override
  void initState() {
    _initData();
    super.initState();
  }

  _initData() async {
    final stored = Prefer.getString('widget_illust_type');
    final index = _typeList.indexOf(stored ?? 'recom');
    if (!mounted) return;
    setState(() => _widgetTypeIndex = index < 0 ? 0 : index);
    if (stored != null && index < 0) await _saveWidgetIllustType('recom');
  }

  Future<void> _saveWidgetIllustType(String type) async {
    await Prefer.setString("widget_illust_type", type);
    try {
      await AppWidgetPlugin.setRecommendType(type);
    } catch (e) {}
  }

  String _welcomePageLabel(BuildContext context, WelcomePageType type) {
    switch (type) {
      case WelcomePageType.home:
        return I18n.of(context).home;
      case WelcomePageType.rank:
        return I18n.of(context).rank;
      case WelcomePageType.quickView:
        return I18n.of(context).quick_view;
      case WelcomePageType.search:
        return I18n.of(context).search;
      case WelcomePageType.setting:
        return I18n.of(context).setting;
      case WelcomePageType.news:
        return I18n.of(context).news;
      case WelcomePageType.bookmark:
        return I18n.of(context).bookmark;
      case WelcomePageType.followed:
        return I18n.of(context).followed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final appleNavigation = usesAppleControls(context);
    Widget preferenceSwitch(SwitchListTile tile) => widget.nativeForm ? tile : _flutterPreferenceSwitch(tile);
    Widget group(String title, List<Widget> rows) {
      return CupertinoListSection.insetGrouped(
        backgroundColor: Colors.transparent,
        margin: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 12),
        header: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
        additionalDividerMargin: 0,
        children: [for (final row in rows) Material(type: MaterialType.transparency, child: row)],
      );
    }
    final body = Observer(builder: (context) {
          final nativeGroups = <SettingsGroup>[];
          Widget section(String title, List<Widget> rows) {
            if (!widget.nativeForm) return group(title, rows);
            nativeGroups.add(SettingsGroup(title, [
              for (final (i, row) in rows.indexed) _nativeRow(i, row),
            ]));
            return const SizedBox.shrink();
          }
          final strings = I18n.of(context);
          final sections = [
            section(strings.more, [
              ListTile(
                key: const ValueKey('target:network'),
                leading: const Icon(Apple.CupertinoIcons.wifi),
                title: Text(I18n.of(context).network),
                trailing: const Icon(Apple.CupertinoIcons.chevron_forward),
                onTap: () => pushSetting(
                  context,
                  NetworkPage(automaticallyImplyLeading: true),
                ),
              ),
              ListTile(
                key: const ValueKey('target:copy_text'),
                leading: const Icon(Apple.CupertinoIcons.info_circle),
                title: Text(I18n.of(context).share_info_format),
                trailing: const Icon(Apple.CupertinoIcons.chevron_forward),
                onTap: () => pushSetting(context, CopyTextPage()),
              ),
              _buildLanguageSelect(),
            ]),
            section(strings.artwork_quality, [
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.square_list),
                title: Text(I18n.of(context).feed_preview_quality),
                trailing: SettingSelectMenu(
                  index: userSetting.feedPreviewQuality,
                  items: [
                    I18n.of(context).medium,
                    I18n.of(context).large,
                    I18n.of(context).source,
                  ],
                  onChange: (index) {
                    userSetting.changeFeedPreviewQuality(index);
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.photo),
                title: Text(
                  I18n.of(context).illustration_detail_page_quality,
                ),
                trailing: SettingSelectMenu(
                  index: userSetting.pictureQuality,
                  items: [
                    I18n.of(context).medium,
                    I18n.of(context).large,
                    I18n.of(context).source,
                  ],
                  onChange: (index) {
                    userSetting.setPictureQuality(index);
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.photo_on_rectangle),
                title: Text(I18n.of(context).manga_detail_page_quality),
                trailing: SettingSelectMenu(
                  index: userSetting.mangaQuality,
                  items: [
                    I18n.of(context).medium,
                    I18n.of(context).large,
                    I18n.of(context).source,
                  ],
                  onChange: (index) {
                    userSetting.setMangaQuality(index);
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.arrow_up_left_arrow_down_right),
                title: Text(I18n.of(context).large_preview_zoom_quality),
                trailing: SettingSelectMenu(
                  index: userSetting.zoomQuality,
                  items: [I18n.of(context).large, I18n.of(context).source],
                  onChange: (index) {
                    userSetting.change(index);
                  },
                ),
              ),
            ]),
            section(strings.layout_mode, [
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.house),
                title: Text(I18n.of(context).welcome_page),
                trailing: SettingSelectMenu(
                  index: userSetting.materialWelcomePageIndex,
                  fixedOrder: true,
                  items: userSetting.materialWelcomePages
                      .map((type) => _welcomePageLabel(context, type))
                      .toList(),
                  onChange: (index) {
                    userSetting.setMaterialWelcomePageIndex(index);
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.square_stack),
                title: Text(I18n.of(context).layout_mode),
                trailing: SettingSelectMenu(
                  index: userSetting.padMode,
                  items: ["V:H", "V:V", "H:H"],
                  onChange: (index) {
                    userSetting.setPadMode(index);
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.device_phone_portrait),
                title: Text(I18n.of(context).crosscount),
                trailing: SettingSelectMenu(
                  index: userSetting.crossAdapt
                      ? 3
                      : userSetting.crossCount - 2,
                  items: ['2', '3', '4', "Adapt"],
                  onChange: (index) async {
                    if (index == 3) {
                      await userSetting.setCrossAdapt(true);
                      if (!widget.nativeForm) pushSetting(context, SettingCrossAdpaterPage(h: false));
                      return;
                    }
                    await userSetting.setCrossAdapt(false);
                    await userSetting.setCrossCount(index + 2);
                    NativeFeedback.showText(
                      text: I18n.of(context).need_to_restart_app,
                    );
                  },
                ),
              ),
              if (!isIPhone) ListTile(
                leading: const Icon(Apple.CupertinoIcons.device_laptop),
                title: Text(I18n.of(context).crosscount),
                trailing: SettingSelectMenu(
                  index: userSetting.hCrossAdapt
                      ? 3
                      : userSetting.hCrossCount - 2,
                  items: ['2', '3', '4', "Adapt"],
                  onChange: (index) async {
                    if (index == 3) {
                      await userSetting.setHCrossAdapt(true);
                      if (!widget.nativeForm) pushSetting(context, SettingCrossAdpaterPage(h: true));
                      return;
                    }
                    await userSetting.setHCrossAdapt(false);
                    userSetting.setHCrossCount(index + 2);
                    NativeFeedback.showText(
                      text: I18n.of(context).need_to_restart_app,
                    );
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.checkmark_circle),
                title: Text(I18n.of(context).max_download_task_running_count),
                trailing: SettingSelectMenu(
                  index: userSetting.maxRunningTask - 1,
                  items: [
                    ...List<String>.generate(10, (i) => "${i + 1}").toList(),
                  ],
                  onChange: (index) {
                    userSetting.setMaxRunningTask(index + 1);
                  },
                ),
              ),
              if (_widgetTypeIndex != -1)
                ListTile(
                  leading: const Icon(Apple.CupertinoIcons.square_grid_2x2),
                  title: Text(I18n.of(context).appwidget_recommend_type),
                  trailing: SettingSelectMenu(
                    index: _widgetTypeIndex,
                    items: [
                      I18n.of(context).recommend,
                      I18n.of(context).rank,
                      I18n.of(context).news,
                    ],
                    onChange: (index) async {
                      final type = _typeList[index];
                      setState(() {
                        _widgetTypeIndex = index;
                      });
                      await _saveWidgetIllustType(type);
                    },
                  ),
                ),
              ListTile(
                leading: const Icon(Apple.CupertinoIcons.eye),
                title: Text(I18n.of(context).nsfw_display_mode),
                trailing: SettingSelectMenu(
                  index: userSetting.nsfwDisplayMode.index,
                  items: [I18n.of(context).nsfw_mask_media, I18n.of(context).nsfw_replace, I18n.of(context).nsfw_show],
                  fixedOrder: true,
                  onChange: (index) => userSetting.setNsfwDisplayMode(NsfwDisplayMode.values[index]),
                ),
              ),
            ]),
            section(strings.browsing_gestures, [
              preferenceSwitch(SwitchListTile(
                value: userSetting.longPressSaveConfirm,
                title: Text(I18n.of(context).long_press_save_confirm),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setLongPressSaveConfirm(value);
                },
              )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.isReturnAgainToExit,
                title: Text(I18n.of(context).return_again_to_exit),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setIsReturnAgainToExit(value);
                },
              )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.swipeChangeArtwork,
                title: Text(I18n.of(context).swipe_to_switch_artworks),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setSwipeChangeArtwork(value);
                },
              )),
              if (Platform.isIOS)
                preferenceSwitch(SwitchListTile(
                  value: userSetting.artworkRightEdgeBack,
                  title: Text(I18n.of(context).artwork_right_edge_back),
                  subtitle: Text(
                    I18n.of(context).artwork_right_edge_back_description,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  onChanged: (value) async {
                    HapticUtil.light();
                    await userSetting.setArtworkRightEdgeBack(value);
                  },
                )),
              if (Platform.isIOS)
                preferenceSwitch(SwitchListTile(
                  value: userSetting.hapticFeedback,
                  title: Text(I18n.of(context).haptic_feedback),
                  onChanged: (value) async {
                    if (value) HapticUtil.light(force: true);
                    userSetting.setHapticFeedback(value);
                  },
                )),
              if (Platform.isIOS)
                preferenceSwitch(SwitchListTile(
                  value: userSetting.nsfwMask,
                  title: Text(
                    Platform.isIOS
                        ? I18n.of(context).recent_screen_mask
                        : I18n.of(context).secure_window,
                  ),
                  onChanged: (value) async {
                    HapticUtil.light();
                    userSetting.changeNsfwMask(value);
                  },
                )),
              if (!Platform.isIOS)
                preferenceSwitch(SwitchListTile(
                  value: userSetting.useSaunceNaoWebview,
                  title: Text(I18n.of(context).open_saucenao_using_webview),
                  onChanged: (value) async {
                    HapticUtil.light();
                    userSetting.setUseSaunceNaoWebview(value);
                  },
                )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.illustDetailSaveSkipLongPress,
                title: Text(I18n.of(context).illust_detail_save_skip_confirm),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setIllustDetailSaveSkipLongPress(value);
                },
              )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.feedAIBadge,
                title: Text(I18n.of(context).show_feed_ai_badge),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setFeedAIBadge(value);
                },
              )),
              if (Platform.isMacOS)
                preferenceSwitch(SwitchListTile(
                  value: Updater.result == Result.yes &&
                      Updater.latestVersion != null &&
                      userSetting.ignoreUpdateVersion == Updater.latestVersion,
                  title: Text(I18n.of(context).ignore_current_version_update),
                  onChanged: (value) async {
                    HapticUtil.light();
                    if (value) {
                      if (Updater.latestVersion == null) {
                        await Updater.check();
                      }
                      if (Updater.result == Result.yes &&
                          Updater.latestVersion != null) {
                        await userSetting.setIgnoreUpdateVersion(
                          Updater.latestVersion,
                        );
                      }
                    } else {
                      await userSetting.setIgnoreUpdateVersion(null);
                    }
                  },
                )),
            ]),
            section(strings.bookmark, [
              preferenceSwitch(SwitchListTile(
                value: userSetting.followAfterStar,
                title: Text(I18n.of(context).follow_after_star),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setFollowAfterStar(value);
                },
              )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.defaultPrivateLike,
                title: Text(I18n.of(context).private_like_by_default),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setDefaultPrivateLike(value);
                },
              )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.saveAfterStar,
                title: Text(
                  I18n.of(context).automatically_download_when_bookmarking,
                ),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setSaveAfterStar(value);
                },
              )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.starAfterSave,
                title: Text(
                  I18n.of(context).automatically_bookmark_when_downloading,
                ),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setStarAfterSave(value);
                },
              )),
              preferenceSwitch(SwitchListTile(
                value: userSetting.autoTagWhenStar,
                title: Text(
                  I18n.of(context).automatically_tag_when_bookmarking,
                ),
                onChanged: (value) async {
                  HapticUtil.light();
                  userSetting.setAutoTagWhenStar(value);
                },
              )),
            ]),
            if (Platform.isIOS) section(strings.more, [
              if (Platform.isIOS)
                preferenceSwitch(SwitchListTile(
                  value: DemoMode.active,
                  title: Text(strings.demo_mode_title),
                  subtitle: Text(strings.demo_mode_hint),
                  onChanged: DemoMode.restart,
                )),
            ]),
          ];
          if (widget.nativeForm) {
            final widths = <SettingsRow>[];
            for (final horizontal in [false, if (!isIPhone) true]) {
              final adaptive = horizontal ? userSetting.hCrossAdapt : userSetting.crossAdapt;
              if (!adaptive) continue;
              final value = horizontal ? userSetting.hCrossAdapterWidth : userSetting.crossAdapterWidth;
              widths.add(SettingsRow(horizontal ? 'landscapeWidth' : 'portraitWidth', strings.grid_column_width,
                kind: 'gridWidth', symbol: horizontal ? 'rectangle' : 'rectangle.portrait',
                value: value.clamp(50, 2160), detail: strings.crosscount, change: (v) async {
                  final width = v as int;
                  if (horizontal) {
                    await userSetting.setHCrossAdapterWidth(width);
                    await userSetting.persisitHCrossAdapterWidth(width);
                  } else {
                    await userSetting.setCrossAdapterWidth(width);
                    await userSetting.persisitCrossAdapterWidth(width);
                  }
                }));
            }
            if (widths.isNotEmpty) nativeGroups.add(SettingsGroup(strings.layout_mode, widths));
            return SettingsForm('quality', strings.quality_setting, nativeGroups);
          }
          return CustomScrollView(slivers: [
            SliverSafeArea(
              top: false,
              sliver: SliverList.list(children: sections),
            ),
          ]);
        });
    if (widget.nativeForm) return body;
    return Scaffold(

      appBar: AppBar(
        centerTitle: appleNavigation ? true : null,
        forceMaterialTransparency: appleNavigation,
        leading: settingsBackButton(context),
        title: Text(I18n.of(context).quality_setting),
      ),
      body: body,
    );
  }

  SettingsRow _nativeRow(int position, Widget row) {
    if (row is SwitchListTile) {
      final title = (row.title as Text).data!;
      return SettingsRow('$position:$title', title, detail: (row.subtitle as Text?)?.data,
        kind: 'toggle', value: row.value, change: (v) => row.onChanged?.call(v as bool));
    }
    final tile = row as ListTile;
    final title = (tile.title as Text).data!;
    final menu = tile.trailing;
    if (menu is SettingSelectMenu) {
      final leading = tile.leading;
      final symbol = switch (leading is Icon ? leading.icon : null) {
        Apple.CupertinoIcons.device_phone_portrait => 'rectangle.portrait',
        Apple.CupertinoIcons.device_laptop => 'rectangle',
        _ => null,
      };
      return SettingsRow('$position:$title', title, kind: 'menu', options: menu.items,
        symbol: symbol, value: menu.index, change: (v) => menu.onChange(v as int));
    }
    final keyVal = tile.key is ValueKey<String> ? (tile.key as ValueKey<String>).value : null;
    if (keyVal == 'target:network') {
      return SettingsRow('network', title, symbol: 'network', target: 'network');
    }
    if (keyVal == 'target:copy_text') {
      return SettingsRow('copy_text', title, symbol: 'square.and.arrow.up.on.square', target: 'copy_text');
    }
    return SettingsRow('$position:$title', title, change: (_) => tile.onTap?.call());
  }

  Widget _buildLanguageSelect() {
    return ListTile(
      leading: const Icon(Apple.CupertinoIcons.globe),
      title: Text(I18n.of(context).select_language),
      trailing: SettingSelectMenu(
        index: userSetting.languageNum,
        items: userSetting.languageList,
        onChange: (index) => userSetting.setLanguageNum(index),
      ),
    );
  }
}

class SettingSelectMenu extends StatefulWidget {
  final int index;
  final List<String> items;
  final bool fixedOrder;
  final FutureOr<void> Function(int) onChange;
  const SettingSelectMenu({
    super.key,
    required this.index,
    required this.items,
    required this.onChange,
    this.fixedOrder = false,
  });

  @override
  State<SettingSelectMenu> createState() => _SettingSelectMenuState();
}

class _SettingSelectMenuState extends State<SettingSelectMenu> {
  int _index = 0;
  late List<String> _items;
  @override
  void initState() {
    _items = widget.items;
    _index = widget.index;
    super.initState();
  }

  @override
  void didUpdateWidget(covariant SettingSelectMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index || oldWidget.items != widget.items) {
      setState(() {
        _index = widget.index;
        _items = widget.items;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (usesNativeFormControls) {
      return GlassChoice(labels: _items, index: _index, fixedOrder: widget.fixedOrder,
        onSelect: (index) {
          if (index == _index) return;
          setState(() => _index = index);
          HapticUtil.selectionClick();
          widget.onChange(index);
        },
      );
    }
    final tablet = usesAppleControls(context);
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(tablet ? 0 : 8)),
      clipBehavior: Clip.antiAlias,
      elevation: 0.0,
      color: tablet ? Colors.transparent : Theme.of(context).colorScheme.secondaryContainer,
      child: GestureDetector(behavior: HitTestBehavior.opaque, 
        onTap: () async {
          HapticUtil.selectionClick();
          final renderBox = context.findRenderObject() as RenderBox;
          var local = renderBox.localToGlobal(Offset.zero);
          var size = MediaQuery.of(context).size;
          final selected = await showMenu<int>(
            context: context,
            position: RelativeRect.fromLTRB(
              local.dx - 20,
              local.dy,
              local.dx + size.width - 20,
              size.height + local.dy,
            ),
            items: <PopupMenuEntry<int>>[
              for (int i = 0; i < _items.length; i++)
                if (widget.fixedOrder)
                  CheckedPopupMenuItem(value: i, checked: i == _index, child: Text(_items[i]))
                else if (i != _index)
                  PopupMenuItem(value: i, child: Text(_items[i])),
            ],
          );
          if (selected == null || selected == _index) {
            return;
          }
          setState(() {
            _index = selected;
          });
          await widget.onChange(selected);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4.0, horizontal: 4.0),
          child: Container(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [SizedBox(width: 8.0), Text("${_items[_index]}")],
                ),
                Icon(Apple.CupertinoIcons.chevron_down),
              ],
            ),
            constraints: BoxConstraints(minWidth: 90),
          ),
        ),
      ),
    );
  }
}
