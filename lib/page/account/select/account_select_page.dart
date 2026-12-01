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

import 'dart:io';

import 'package:flutter/cupertino.dart'
    show CupertinoButton, CupertinoColors, CupertinoIcons;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/apple_controls.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/page/login/login_page.dart';

class AccountSelectPage extends StatefulWidget {
  static Future<void> show(BuildContext context) async {
    if (Platform.isIOS) {
      await accountStore.fetch();
      if (!context.mounted) return;
      final strings = I18n.of(context);
      final accounts = accountStore.accounts.toList();
      final result = await const MethodChannel('pixez/settings').invokeMethod<Map>('showAccounts', {
        'title': strings.account_change,
        'loginTitle': strings.login,
        'cancelTitle': strings.cancel,
        'accounts': [
          for (final (index, account) in accounts.indexed)
            {
              'id': index,
              'userId': account.userId,
              'name': account.name,
              'email': account.hiddenEmail(),
              'active': account.userId == accountStore.now?.userId,
            },
        ],
      });
      if (!context.mounted || result == null) return;
      final action = result['action'];
      if (action == 'select') {
        final index = result['index'] as int?;
        if (index != null && index >= 0 && index < accounts.length) {
          if (accounts[index].userId != accountStore.now?.userId) {
            await accountStore.select(index);
          }
        }
      } else if (action == 'delete') {
        final index = result['id'] as int?;
        if (index != null && index >= 0 && index < accounts.length && accounts[index].id != null) {
          await accountStore.deleteSingle(accounts[index].id!);
        }
      } else if (action == 'login') {
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(builder: (_) => LoginPage()),
        );
      }
      return;
    }
    if (MediaQuery.sizeOf(context).shortestSide >= 600) {
      await showDialog<void>(context: context, builder: (_) => Dialog(
        backgroundColor: Platform.isIOS
            ? CupertinoColors.systemGroupedBackground.resolveFrom(context)
            : null,
        child: SizedBox(width: 390, child: AccountSelectPage()),
      ));
    } else {
      await showModalBottomSheet<void>(context: context, useRootNavigator: true,
        showDragHandle: true, isScrollControlled: true, useSafeArea: true,
        backgroundColor: Platform.isIOS
            ? CupertinoColors.systemGroupedBackground.resolveFrom(context)
            : null,
        builder: (_) => AccountSelectPage());
    }
  }

  @override
  _AccountSelectPageState createState() => _AccountSelectPageState();
}

class _AccountSelectPageState extends State<AccountSelectPage> {
  @override
  void initState() {
    accountStore.fetch();
    super.initState();
  }

  Color? _groupedBackground(BuildContext context) => Platform.isIOS
      ? CupertinoColors.systemGroupedBackground.resolveFrom(context)
      : Theme.of(context).colorScheme.surface;

  void _openLogin() {
    final nav = Navigator.of(context, rootNavigator: true);
    Navigator.pop(context);
    nav.push(MaterialPageRoute(builder: (_) => LoginPage()));
  }

  @override
  Widget build(BuildContext context) {
    return Observer(builder: (context) {
      final accounts = accountStore.accounts.toList();
      return Material(color: Colors.transparent, child: SafeArea(top: false, child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .72),
        child: ColoredBox(color: _groupedBackground(context)!, child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 8, 2),
              child: Row(children: [
                Expanded(child: Text(I18n.of(context).account_change,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge)),
                Semantics(
                  button: true,
                  label: I18n.of(context).login,
                  child: CupertinoButton(
                    padding: const EdgeInsets.all(8),
                    onPressed: _openLogin,
                    child: const Icon(CupertinoIcons.add, size: 22),
                  ),
                ),
              ]),
            ),
            Flexible(child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 4), children: [
              if (accounts.isNotEmpty)
                SettingsSection(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final (index, account) in accounts.indexed) ...[
                      if (index > 0) const Divider(height: 0.5, indent: 16),
                      ListTile(
                        leading: PainterAvatar(url: account.userImage, id: int.parse(account.userId)),
                        title: Text(account.name),
                        subtitle: Text(account.hiddenEmail()),
                        trailing: account.userId == accountStore.now?.userId
                            ? const Icon(CupertinoIcons.check_mark)
                            : Semantics(
                                button: true,
                                label: I18n.of(context).delete,
                                child: CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size.square(32),
                                  onPressed: () => accountStore.deleteSingle(account.id!),
                                  child: const Icon(CupertinoIcons.trash, color: CupertinoColors.systemRed, size: 20),
                                ),
                              ),
                        onTap: () async {
                          final index = accountStore.accounts.indexOf(account);
                          if (index < 0) return;
                          if (account.userId != accountStore.now?.userId) await accountStore.select(index);
                          if (context.mounted) Navigator.pop(context);
                        },
                      ),
                    ],
                  ]),
                ),
              SettingsSection(
                child: ListTile(
                  leading: const Icon(CupertinoIcons.person_add),
                  title: Text(I18n.of(context).login),
                  trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
                  onTap: _openLogin,
                ),
              ),
            ])),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
              child: CupertinoButton(
                onPressed: () => Navigator.pop(context),
                child: Text(I18n.of(context).cancel),
              ),
            ),
          ],
        )),
      )));
    });
  }
}
