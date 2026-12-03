import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:pixez/bridge/native_apple_platform.dart';
import 'package:pixez/bridge/settings_form.dart';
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

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/about/contributors.dart';

class AboutPage extends StatelessWidget {
  final bool? newVersion;

  const AboutPage({super.key, this.newVersion, this.nativeForm = true});
  final bool nativeForm;

  @override
  Widget build(BuildContext context) {
    return AboutContent(
      nativeForm: true,
      newVersion: newVersion ?? false,
      onCheckUpdates: kDebugMode
          ? () => NativeApplePlatform.openUrl(
                'https://github.com/${Constants.repositoryPath}/releases',
              )
          : null,
    );
  }
}

class AboutContent extends StatelessWidget {
  const AboutContent({
    super.key,
    required this.newVersion,
    this.onCheckUpdates,
    this.nativeForm = true,
  });

  final bool newVersion, nativeForm;
  final VoidCallback? onCheckUpdates;

  static const _repositoryUrl = 'https://github.com/${Constants.repositoryPath}';
  static const _upstreamUrl = 'https://github.com/Notsfsssf/pixez-flutter';

  @override
  Widget build(BuildContext context) {
    final strings = I18n.of(context);
    final credits = [
      (
        'Perol_Notsfsssf',
        strings.perol_message,
        'assets/images/me.jpg',
        null,
      ),
      (
        'Right now',
        strings.right_now_message,
        'assets/images/right_now.jpg',
        null,
      ),
      (
        'Skimige',
        strings.skimige_message,
        null,
        DemoMode.active ? DemoMode.image(32) : contributorAvatarUrl('9017470'),
      ),
      for (final contributor in originalContributors)
        (
          contributor.name,
          contributor.detail,
          null,
          DemoMode.active
              ? DemoMode.image(32 + int.parse(contributor.avatar) % 4)
              : contributorAvatarUrl(contributor.avatar),
        ),
    ];
    return SettingsForm('about', strings.about, [
      SettingsGroup('', [
        if (Constants.hasAppleBranding) ...[
          SettingsRow('brand', Constants.appleAppName, kind: 'text', detail: Constants.appleAppTagline),
          SettingsRow('repo', 'GitHub · Duke486/PixAP', symbol: 'link', change: (_) async {
            await NativeApplePlatform.openUrl(_repositoryUrl);
          }),
        ],
        SettingsRow('origin', strings.about_origin, kind: 'text'),
        SettingsRow('upstream', strings.about_original_project, symbol: 'link', change: (_) async {
          await NativeApplePlatform.openUrl(_upstreamUrl);
        }),
        if (onCheckUpdates != null)
          SettingsRow(
            'updates',
            strings.check_for_updates,
            detail: newVersion ? strings.new_version_update_information : null,
            change: (_) => onCheckUpdates!(),
          ),
      ]),
      SettingsGroup('', [
        SettingsRow('license', strings.about_open_source_licenses, detail: 'GNU GPL v3', symbol: 'doc.text',
          change: (_) => showLicensePage(context: context, applicationName: Constants.displayName)),
        SettingsRow('signing', strings.about_signing_certificate, kind: 'text',
          detail: strings.about_signing_certificate_summary, symbol: 'checkmark.seal'),
        SettingsRow('share', strings.share, symbol: 'square.and.arrow.up', change: (_) async {
          await NativeApplePlatform.shareText(Constants.displayName);
        }),
      ]),
      SettingsGroup(strings.about_original_credits, [
        for (final (name, detail, asset, url) in credits)
          SettingsRow(name, name, kind: 'credit', detail: detail, value: asset ?? url),
      ]),
    ]);
  }
}
