import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/er/prefer.dart';
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/bridge/settings_form.dart';
import 'package:pixez/component/confirm_action.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/component/apple_controls.dart';
import 'package:flutter/cupertino.dart' show CupertinoColors, CupertinoIcons;

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/glance_illust_persist.dart';
import 'package:pixez/page/history/history_store.dart';

class DataExportPage extends HookConsumerWidget {
  const DataExportPage({super.key, this.nativeForm = false});
  final bool nativeForm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demoCache = useState(Prefer.getInt('demo_cache_mb') ?? 24);
    Future<void> clear() async {
      await _showClearCacheDialog(context);
      if (context.mounted && DemoMode.active) demoCache.value = Prefer.getInt('demo_cache_mb') ?? 24;
    }
    final data = _actions(context, ref);
    final strings = I18n.of(context);
    if (nativeForm) {
      return SettingsForm('data', strings.app_data, [
        SettingsGroup('', [
          for (final (i, item) in data.indexed) SettingsRow('data_$i', item.title, kind: 'importExport',
            symbol: _symbolFor(i), options: [strings.import_title, strings.export],
            change: (v) => v == 'import' ? item.onImport() : item.onExport()),
        ]),
        SettingsGroup('', [SettingsRow('clear', strings.clear_all_cache, kind: 'destructive',
          detail: DemoMode.active ? '${demoCache.value} MB' : null, symbol: 'trash', change: (_) => clear())]),
      ]);
    }
    final errorColor = CupertinoColors.systemRed.resolveFrom(context);
    return Scaffold(

      appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context), title: Text(I18n.of(context).app_data)),
      body: SingleChildScrollView(
        child: Column(
          children: [
            SettingsSection(
              margin: EdgeInsets.all(8.0),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (i, item) in data.indexed) ...[
                  if (i > 0) const Divider(),
                  _buildAppDataListTile(context, item.title, item.icon, item.onExport, item.onImport),
                ],
              ]),
            ),
            const SizedBox(height: 24),
            SettingsSection(
              margin: EdgeInsets.symmetric(horizontal: 8.0),
              child: ListTile(
                leading: Icon(
                  CupertinoIcons.trash,
                  color: errorColor,
                ),
                title: Text(
                  I18n.of(context).clear_all_cache,
                  style: TextStyle(color: errorColor),
                ),
                onTap: () async {
                  try {
                    await _showClearCacheDialog(context);
                  } catch (e) {}
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<({String title, IconData icon, Future<void> Function() onImport, Future<void> Function() onExport})> _actions(BuildContext context, WidgetRef ref) => [
        (title: I18n.of(context).search_history, icon: Apple.CupertinoIcons.search, onExport: () async {
            try {
              await tagHistoryStore.exportData(context);
            } catch (e) {
              print(e);
            }
          },
          onImport: () async {
            try {
              await tagHistoryStore.importData();
            } catch (e) {
              print(e);
              NativeFeedback.showText(text: e.toString());
            }
          },
        ),
        (title: I18n.of(context).bookmark_tag, icon: Apple.CupertinoIcons.star, onExport: () async {
            try {
              await bookTagStore.exportData(context);
            } catch (e) {
              print(e);
            }
          },
          onImport: () async {
            try {
              await bookTagStore.importData();
            } catch (e) {
              print(e);
              NativeFeedback.showText(text: e.toString());
            }
          },
        ),
        (title: I18n.of(context).illust_history, icon: Apple.CupertinoIcons.photo_on_rectangle, onExport: () async {
            try {
              await ref.read(historyProvider.notifier).fetch();
              await ref.read(historyProvider.notifier).exportData(context);
            } catch (e) {
              print(e);
            }
          },
          onImport: () async {
            try {
              await ref.read(historyProvider.notifier).fetch();
              await ref.read(historyProvider.notifier).importData();
            } catch (e) {
              print(e);
              NativeFeedback.showText(text: e.toString());
            }
          },
        ),
        (title: I18n.of(context).novel_history, icon: Apple.CupertinoIcons.book, onExport: () async {
            try {
              await novelHistoryStore.fetch();
              await novelHistoryStore.exportData(context);
            } catch (e) {
              print(e);
            }
          },
          onImport: () async {
            try {
              await novelHistoryStore.fetch();
              await novelHistoryStore.importData();
            } catch (e) {
              print(e);
              NativeFeedback.showText(text: e.toString());
            }
          },
        ),
        (title: I18n.of(context).mute_data, icon: Apple.CupertinoIcons.nosign, onExport: () async {
            try {
              await muteStore.export(context);
            } catch (e) {
              print(e);
            }
          },
          onImport: () async {
            try {
              await muteStore.importFile();
            } catch (e) {
              print(e);
              NativeFeedback.showText(text: e.toString());
            }
          },
        ),
  ];

  Future _showClearCacheDialog(BuildContext context) async {
    final accepted = await confirmAction(context, title: I18n.of(context).clear_all_cache, action: I18n.of(context).clear, destructive: true);
    if (!accepted) return;
    if (DemoMode.active) {
      await Prefer.setInt('demo_cache_mb', 0);
      return;
    }
    try {
      final temp = await getTemporaryDirectory();
      await temp.delete(recursive: true);
      await cleanGlanceData();
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(I18n.of(context).failed)),
      );
    }
  }

  Future<void> cleanGlanceData() => GlanceIllustPersistProvider.clearCache();

  String _symbolFor(int index) => switch (index) {
        0 => 'magnifyingglass',
        1 => 'star',
        2 => 'photo.on.rectangle',
        3 => 'book',
        4 => 'nosign',
        _ => 'doc',
      };

  Widget _buildAppDataListTile(
    BuildContext context,
    String title,
    IconData icon,
    Function() onExport,
    Function() onImport,
  ) {
    return ListTile(
      title: Text(title),
      leading: Icon(icon),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassActionButton(compact: true, label: I18n.of(context).import_title, onPressed: () => onImport()),
          const SizedBox(width: 4),
          GlassActionButton(compact: true, label: I18n.of(context).export, onPressed: () => onExport()),
        ],
      ),
    );
  }
}
