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

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/about/last_release.dart';
import 'package:url_launcher/url_launcher_string.dart';

class UpdatePage extends StatefulWidget {
  @override
  _UpdatePageState createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  Dio _dio = Dio();

  @override
  void initState() {
    super.initState();
    initData();
  }

  LastRelease? lastRelease;
  dynamic error;

  initData() async {
    try {
      Response response = await _dio.get(
        Constants.latestReleaseApi,
      );
      final result = LastRelease.fromJson(response.data);
      if (!mounted) return;
      setState(() {
        lastRelease = result;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(I18n.of(context).update)),
      body: lastRelease == null
          ? Builder(
              builder: (_) {
                return error == null
                    ? Container(
                        child: Center(child: Apple.CupertinoActivityIndicator()),
                      )
                    : Center(child: TextButton(onPressed: () { setState(() => error = null); initData(); }, child: Text(I18n.of(context).loading_failed_retry_message)));
              },
            )
          : ListView(
              children: <Widget>[
                ListTile(
                  title: Text(I18n.of(context).latest_version),
                  subtitle: Text(lastRelease!.tagName ?? ''),
                ),
                ListTile(
                  title: Text(I18n.of(context).download_address),
                  subtitle: SelectableText(
                    Constants.latestReleaseUrl,
                  ),
                  onTap: () {
                    try {
                      launchUrlString(
                        Constants.latestReleaseUrl,
                      );
                    } catch (e) {}
                  },
                ),
                ListTile(
                  title: Text(I18n.of(context).new_version_update_information),
                  subtitle: Text(lastRelease!.body ?? ''),
                ),
              ],
            ),
      floatingActionButton: Apple.CupertinoButton.filled(
        padding: const EdgeInsets.all(14),
        borderRadius: BorderRadius.circular(28),
        onPressed: () {
          setState(() {
            error = null;
            lastRelease = null;
          });
          initData();
        },
        child: const Icon(Apple.CupertinoIcons.refresh, color: Colors.white),
      ),
    );
  }
}
