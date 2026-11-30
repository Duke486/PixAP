import 'package:flutter/cupertino.dart' as Apple;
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

import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'dart:io';
import 'package:pixez/main.dart';
import 'package:pixez/page/account/edit/account_edit_page.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pixez/component/selectable_html.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/page/follow/follow_list.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';

class UserDetailPage extends StatefulWidget {
  final UserDetail? userDetail;
  final bool isNewNested;
  final bool? isNovel;

  UserDetailPage({
    Key? key,
    required this.userDetail,
    this.isNewNested = false,
    this.isNovel,
  }) : super(key: key);

  @override
  _UserDetailPageState createState() => _UserDetailPageState();
}

class _UserDetailPageState extends State<UserDetailPage> {
  bool _isNovel = false;
  bool _isNewNested = false;

  @override
  void initState() {
    _isNewNested = widget.isNewNested;
    _isNovel = widget.isNovel ?? false;
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    var detail = widget.userDetail;
    var profile = widget.userDetail?.profile;
    var public = widget.userDetail?.profile_publicity;
    if (_isNewNested)
      return SafeArea(
        top: false,
        bottom: false,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
          },
          child: Builder(
            builder: (context) {
              return _buildScrollView(context, detail, profile, public);
            },
          ),
        ),
      );
    return _buildScrollView(context, detail, profile, public);
  }

  CustomScrollView _buildScrollView(
    BuildContext context,
    UserDetail? detail,
    Profile? profile,
    Profile_publicity? public,
  ) {
    final rows = <DataRow>[
      DataRow(
        cells: [
          DataCell(Text(I18n.of(context).painter_id)),
          DataCell(
            Text(detail?.user.id.toString() ?? ""),
            onTap: () {
              try {
                Clipboard.setData(
                  ClipboardData(text: detail!.user.id.toString()),
                );
              } catch (e) {}
            },
          ),
        ],
      ),
      DataRow(
        cells: [
          DataCell(Text(I18n.of(context).total_follow_users)),
          DataCell(
            Text(detail?.profile.total_follow_users.toString() ?? ""),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (BuildContext context) {
                    return Scaffold(
                      appBar: AppBar(title: Text(I18n.of(context).followed)),
                      body: detail == null
                          ? Container()
                          : FollowList(id: detail.user.id, isNovel: _isNovel),
                    );
                  },
                ),
              );
            },
          ),
        ],
      ),
      DataRow(
        cells: [
          DataCell(Text(I18n.of(context).total_mypixiv_users)),
          DataCell(
            Text(detail?.profile.total_mypixiv_users.toString() ?? ""),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (BuildContext context) {
                    return Scaffold(
                      appBar: AppBar(),
                      body: detail == null
                          ? Container()
                          : FollowList(id: detail.user.id, isFollowMe: true),
                    );
                  },
                ),
              );
            },
          ),
        ],
      ),
      DataRow(
        cells: [
          DataCell(Text(I18n.of(context).twitter_account)),
          DataCell(
            Text(profile?.twitter_account ?? ""),
            onTap: () async {
              final url = profile?.twitter_url;
              if (url != null) {
                try {
                  if (Platform.isIOS) {
                    await launchUrlString(
                      url,
                      mode: LaunchMode.externalApplication,
                    );
                  } else {
                    await launchUrlString(url);
                  }
                } catch (e) {
                  SharePlus.instance.share(ShareParams(text: url));
                }
              }
            },
          ),
        ],
      ),
      DataRow(
        cells: [
          DataCell(Text(I18n.of(context).gender)),
          DataCell(Text(detail?.profile.gender ?? "")),
        ],
      ),
      DataRow(
        cells: [
          DataCell(Text(I18n.of(context).job)),
          DataCell(Text(detail?.profile.job ?? "")),
        ],
      ),
      DataRow(
        cells: [
          DataCell(Text('Pawoo')),
          DataCell(
            Text(public?.pawoo != null ? 'Link' : 'none'),
            onTap: () async {
              if (public?.pawoo == null || !public!.pawoo) return;
              var url = detail?.profile.pawoo_url;
              try {
                await launchUrlString(url!);
              } catch (e) {}
            },
          ),
        ],
      ),
    ];
    return CustomScrollView(
      key: PageStorageKey<String>("user_detail"),
      slivers: [
        if (detail != null && detail.user.id.toString() == accountStore.now?.userId)
          SliverToBoxAdapter(child: ListTile(
            leading: const Icon(Icons.manage_accounts_outlined),
            title: Text(I18n.of(context).account_message),
            onTap: () => pushSetting(context, AccountEditPage()),
          )),
        if (_isNewNested)
          SliverOverlapInjector(
            handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
          ),
        if (usesAppleControls(context))
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 18, 22, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if ((detail?.user.comment ?? '').trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: SelectionArea(
                            child: SelectableHtml(data: detail!.user.comment!),
                          ),
                        ),
                      Text(
                        detail?.user.name ?? '',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 14),
                      LayoutBuilder(
                        builder: (context, box) {
                          final width = box.maxWidth >= 480
                              ? (box.maxWidth - 12) / 2
                              : box.maxWidth;
                          return Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            children: [
                              for (final row in rows)
                                SizedBox(
                                  width: width,
                                  child: Material(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(14),
                                    clipBehavior: Clip.antiAlias,
                                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: row.cells.last.onTap,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 12,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  DefaultTextStyle(
                                                    style: Theme.of(
                                                      context,
                                                    ).textTheme.labelMedium!,
                                                    child:
                                                        row.cells.first.child,
                                                  ),
                                                  const SizedBox(height: 4),
                                                  DefaultTextStyle(
                                                    style: Theme.of(
                                                      context,
                                                    ).textTheme.titleMedium!,
                                                    child: row.cells.last.child,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (row.cells.last.onTap != null)
                                              const Icon(
                                                Apple.CupertinoIcons.chevron_right,
                                                size: 16,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: Card(
                child: SelectionArea(
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child:
                        widget.userDetail?.user.comment != null &&
                            widget.userDetail?.user.comment!.isNotEmpty == true
                        ? SelectableHtml(data: widget.userDetail!.user.comment!)
                        : SelectableHtml(data: '~'),
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: IPadSurface(
                maxWidth: 800,
                glass: false,
                child: DataTable(
                  columns: <DataColumn>[
                    DataColumn(label: Text(I18n.of(context).nickname)),
                    DataColumn(
                      label: Expanded(child: Text(detail?.user.name ?? "")),
                    ),
                  ],
                  rows: rows,
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(child: Container(height: 200)),
        ],
      ],
    );
  }
}
