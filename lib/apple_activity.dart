import 'dart:io';

import 'package:flutter/services.dart';

import 'language.dart';
import 'live.dart' show Group, groupOf;

const _channel = MethodChannel('bamdude/farm_activity');

Future<bool> _invoke(String method, [Map<String, int>? counts]) async {
  if (!Platform.isIOS) return false;
  try {
    return await _channel.invokeMethod<bool>(method, counts) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

Future<bool> appleActivityAvailable() => _invoke('available');

/// Only call after a complete, successful foreground refresh. Keep identifiers,
/// job names, server details and credentials off the Lock Screen.
Future<void> updateAppleActivity(List<Map<String, dynamic>> rows) async {
  if (!Platform.isIOS) return;
  final counts = {for (final group in Group.values) group.name: 0};
  for (final row in rows) {
    counts.update(groupOf(row).name, (n) => n + 1);
  }
  if (counts['printing'] == 0 &&
      counts['attention'] == 0 &&
      counts['ready'] == 0) {
    return endAppleActivity();
  }
  await _invoke('update', {
    ...counts,
    'ukrainian': language.value.languageCode == 'uk' ? 1 : 0,
  });
}

Future<void> endAppleActivity() async {
  await _invoke('end');
}
