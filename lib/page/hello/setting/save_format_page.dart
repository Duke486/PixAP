import 'package:flutter/cupertino.dart'
    show CupertinoButton, CupertinoColors, CupertinoIcons, CupertinoTextField;
import 'dart:io';

import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/component/apple_controls.dart';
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

import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/utils/haptic_util.dart';

class SaveFormatPage extends StatefulWidget {
  @override
  _SaveFormatPageState createState() => _SaveFormatPageState();
}

class _SaveFormatPageState extends State<SaveFormatPage> {
  late TextEditingController _textEditingController;
  final badText = ['/', '\\', ':', ' '];

  @override
  void initState() {
    _textEditingController = TextEditingController(text: userSetting.format);
    super.initState();
    _textEditingController.addListener(() {
      bool needBack = false;
      String beforeText = _textEditingController.text;
      badText.forEach((element) {
        if (_textEditingController.text.contains(element)) {
          needBack = true;
          beforeText = beforeText.replaceAll(element, "");
        }
      });
      if (needBack) {
        NativeFeedback.showText(text: "illegal text");
        _textEditingController.text = beforeText;
      }
    });
  }

  @override
  void dispose() {
    _textEditingController.dispose();
    super.dispose();
  }

  Widget _buildActionText(BuildContext context, String text) => CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      minimumSize: Size.zero,
      color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
      borderRadius: BorderRadius.circular(8),
      onPressed: () {
        if (_textEditingController.selection.end == -1) return;
        var insertText = "{$text}";
        if (text == "_") insertText = "_";
        final textSelection = _textEditingController.selection;
        _textEditingController.text = _textEditingController.text
            .replaceRange(textSelection.start, textSelection.end, insertText);
        _textEditingController.selection = textSelection.copyWith(
            baseOffset: textSelection.start + insertText.length,
            extentOffset: textSelection.start + insertText.length);
      },
      child: Text(text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: CupertinoColors.label.resolveFrom(context),
          )));
  String intialFormat = "{illust_id}_p{part}";

  Color? _groupedBackground(BuildContext context) => Platform.isIOS
      ? CupertinoColors.systemGroupedBackground.resolveFrom(context)
      : null;

  Widget _buildFormatRow(
    BuildContext context,
    String token,
    String description, {
    bool divider = false,
  }) {
    return Column(children: [
      if (divider) const Divider(height: 0.5, indent: 16),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Expanded(
            child: Text(
              token,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(fontFamily: 'monospace'),
            ),
          ),
          Text(
            description,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
          ),
        ]),
      ),
    ]);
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
        title: Text(I18n.of(context).save_format),
        actions: <Widget>[
          IconButton(
              icon: Icon(CupertinoIcons.refresh),
              onPressed: () async {
                _textEditingController.text = intialFormat;
                await userSetting.setFormat(intialFormat);
              }),
          IconButton(
              icon: Icon(CupertinoIcons.arrow_down_to_line),
              onPressed: () {
                var needBack = false;
                badText.forEach((element) {
                  if (_textEditingController.text.contains(element)) {
                    needBack = true;
                  }
                });
                if (!_textEditingController.text.contains('{part}')) {
                  NativeFeedback.showText(
                      text: I18n.of(context)
                          .save_format_lose_part_warning('{part}'));
                  return;
                }
                if (_textEditingController.text.isNotEmpty && !needBack)
                  Navigator.of(context).pop(_textEditingController.text);
              }),
        ],
      ),
      body: ListView(children: [
        SettingsSection(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: CupertinoTextField(
              controller: _textEditingController,
              placeholder: 'Input File Name Format',
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              autocorrect: false,
              decoration: BoxDecoration(
                color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: <Widget>[
              _buildActionText(context, "title"),
              _buildActionText(context, "_"),
              _buildActionText(context, "part"),
              _buildActionText(context, "illust_id"),
              _buildActionText(context, "user_id"),
              _buildActionText(context, "user_name"),
            ],
          ),
        ),
        SettingsSection(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Observer(builder: (_) {
            return glassSwitchTile(SwitchListTile(
              title: Text(I18n.of(context).clear_old_format_file),
              subtitle: Text(I18n.of(context).clear_old_format_file_message),
              onChanged: (bool value) {
                HapticUtil.light();
                userSetting.setIsClearnOldFormatFile(value);
              },
              value: userSetting.isClearOldFormatFile,
            ));
          }),
        ),
        SettingsSection(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _buildFormatRow(context, '{illust_id}', I18n.of(context).illust_id),
            _buildFormatRow(context, '{title}', I18n.of(context).title, divider: true),
            _buildFormatRow(context, '{user_id}', I18n.of(context).painter_id, divider: true),
            _buildFormatRow(context, '{user_name}', I18n.of(context).painter_name, divider: true),
            _buildFormatRow(context, '{part}', I18n.of(context).which_part, divider: true),
          ]),
        ),
      ]),
    );
  }
}
