import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoPageRoute;

const _settingsRoute = RouteSettings(name: '/more/detail');

Future<T?> pushSetting<T>(BuildContext context, Widget page) {
  final route = defaultTargetPlatform == TargetPlatform.iOS
      ? CupertinoPageRoute<T>(settings: _settingsRoute, allowSnapshotting: false, builder: (_) => page)
      : MaterialPageRoute<T>(settings: _settingsRoute, builder: (_) => Scaffold(body: page));
  return Navigator.of(context).push(route);
}

bool inSettingsNavigation(BuildContext context) =>
    defaultTargetPlatform == TargetPlatform.iOS && ModalRoute.settingsOf(context)?.name == _settingsRoute.name;

Widget? settingsBackButton(BuildContext context) {
    if (!inSettingsNavigation(context) ||
        ModalRoute.of(context)?.canPop != true) return null;
    return Align(alignment: AlignmentDirectional.centerStart, widthFactor: 1, child: SizedBox.square(dimension: 44, child: IconButton(
      icon: const Icon(CupertinoIcons.back, size: 22),
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: () => Navigator.of(context).maybePop(),
    )));
  }
