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

import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoColors;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/page/login/login_page.dart';

class AccountSelectPage extends StatefulWidget {
  static Future<void> show(BuildContext context) async {
    if (MediaQuery.sizeOf(context).shortestSide >= 600) {
      await showDialog<void>(context: context, builder: (_) => Dialog(
        child: SizedBox(width: 390, child: AccountSelectPage()),
      ));
    } else {
      await showModalBottomSheet<void>(context: context, useRootNavigator: true,
        showDragHandle: true, isScrollControlled: true, useSafeArea: true,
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

  @override
  Widget build(BuildContext context) {
    return Observer(builder: (context) {
      final accounts = accountStore.accounts.toList();
      return Material(color: Colors.transparent, child: SafeArea(top: false, child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .72),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.all(16), child: Text(I18n.of(context).account_change,
            style: Theme.of(context).textTheme.titleLarge)),
          Flexible(child: ListView(shrinkWrap: true, children: [
            for (final account in accounts) ListTile(
              leading: PainterAvatar(url: account.userImage, id: int.parse(account.userId)),
              title: Text(account.name), subtitle: Text(account.hiddenEmail()),
              trailing: account.userId == accountStore.now?.userId
                ? const Icon(CupertinoIcons.check_mark)
                : IconButton(icon: const Icon(CupertinoIcons.trash, color: CupertinoColors.systemRed),
                  onPressed: () => accountStore.deleteSingle(account.id!)),
              onTap: () async {
                final index = accountStore.accounts.indexOf(account);
                if (index < 0) return;
                if (account.userId != accountStore.now?.userId) await accountStore.select(index);
                if (context.mounted) Navigator.pop(context);
              },
            ),
          ])),
          ListTile(leading: const Icon(CupertinoIcons.add), title: Text(I18n.of(context).login),
            onTap: () { final nav = Navigator.of(context, rootNavigator: true); Navigator.pop(context);
              nav.push(MaterialPageRoute(builder: (_) => LoginPage())); }),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(I18n.of(context).cancel)),
        ]),
      )));
    });
  }
}
