import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';

Future<DateTime?> pickRankDate(
  BuildContext context,
  DateTime earliest,
  DateTime latest,
  DateTime initial,
) async {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    List<int> parts(DateTime date) => [date.year, date.month, date.day];
    try {
      final strings = I18n.of(context);
      final result = await const MethodChannel('pixez/rankDatePicker')
          .invokeListMethod<int>('pick', {
            'initial': parts(initial),
            'minimum': parts(earliest),
            'maximum': parts(latest),
            'title': MaterialLocalizations.of(context).datePickerHelpText,
            'cancel': strings.cancel,
            'done': strings.ok,
            'locale': Localizations.localeOf(context).toLanguageTag(),
            'dark': Theme.of(context).brightness == Brightness.dark,
          });
      return result == null || result.length != 3
          ? null
          : DateTime(result[0], result[1], result[2]);
    } on MissingPluginException {
      // Use the in-app calendar when the native bridge is unavailable.
    } on PlatformException {
      // Use the in-app calendar when iOS cannot present the picker.
    }
  }
  if (!context.mounted) return null;
  return showDatePicker(
    context: context,
    initialDate: initial,
    locale: userSetting.locale,
    firstDate: earliest,
    lastDate: latest,
  );
}
