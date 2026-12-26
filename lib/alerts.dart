import 'language.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:home_widget/home_widget.dart';
import 'package:workmanager/workmanager.dart';

import 'bamdude.dart';
import 'connect.dart' show vault, sessionKey;
import 'printer.dart' show hmsCode;

const task = 'farmStatus',
    readyKey = 'farm.readyThreshold',
    etaKey = 'farm.etaThreshold',
    offlineKey = 'farm.offline',
    alertKey = 'farm.alerts',
    photoKey = 'farm.photo',
    glassKey = 'farm.glass',
    bgKey = 'farm.background';
final notifications = FlutterLocalNotificationsPlugin();
final requested = ValueNotifier<({int id, bool review})?>(null);
void handleTap(NotificationResponse r) {
  final id = int.tryParse(r.payload ?? '');
  if (id != null) requested.value = (id: id, review: r.actionId == 'review');
}

Future<void> setupNotifications() async {
  await notifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_farm'),
    ),
    onDidReceiveNotificationResponse: handleTap,
  );
}

Future<void> initAndroid() async {
  if (!Platform.isAndroid) return;
  try {
    await setupNotifications();
    final launch = await notifications.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true &&
        launch?.notificationResponse != null) {
      handleTap(launch!.notificationResponse!);
    }
    await Workmanager().initialize(background);
  } catch (_) {}
}

@pragma('vm:entry-point')
void background() {
  Workmanager().executeTask((_, _) async {
    WidgetsFlutterBinding.ensureInitialized();
    await restoreLanguage();
    BamDude? api;
    try {
      final saved = await vault.read(key: sessionKey);
      if (saved == null || await vault.read(key: bgKey) != 'true') return true;
      final session = jsonDecode(saved) as Json;
      if (serverUrl(session['server']).scheme != 'https') return true;
      api = BamDude(session['server'])
        ..key = session['key']
        ..access = session['access'];
      final ids = await api.printers();
      final rows = await api.statuses(ids);
      if (rows.length == ids.length &&
          await vault.read(key: sessionKey) == saved &&
          await vault.read(key: bgKey) == 'true') {
        await setupNotifications();
        await report(api, rows);
      }
    } catch (_) {
      /* Leave the last successful timestamp visible. */
    } finally {
      api?.close();
    }
    return true;
  });
}

Future<void> configureAlerts(bool enabled, bool photos, bool bg) async {
  if (!Platform.isAndroid) return;
  if (enabled) {
    await setupNotifications();
    final granted = await notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
    if (granted != true) {
      throw FarmError(tr.msgAllowNotificationsInAndroidSettings);
    }
  }
  if (bg && await vault.read(key: sessionKey) == null) {
    throw FarmError(tr.msgSaveYourSignInForBackgroundUpdates);
  }
  await vault.write(key: alertKey, value: '$enabled');
  await vault.write(key: photoKey, value: '${enabled && photos}');
  await vault.write(key: bgKey, value: '$bg');
  if (bg) {
    await Workmanager().registerPeriodicTask(
      task,
      task,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } else {
    await Workmanager().cancelByUniqueName(task);
  }
  if (!enabled) await notifications.cancelAll();
}

Future<void> clearAndroid() async {
  if (!Platform.isAndroid) return;
  requested.value = null;
  lastSignature = null;
  for (final k in [
    bgKey,
    alertKey,
    photoKey,
    readyKey,
    etaKey,
    offlineKey,
    'events',
  ]) {
    await vault.delete(key: k);
  }
  await Workmanager().cancelByUniqueName(task);
  await notifications.cancelAll();
  await HomeWidget.saveWidgetData<String>('summary', tr.msgOpenApp);
  await HomeWidget.updateWidget(androidName: 'FarmWidget');
}

String? event(Json p, {AppLocalizations? strings}) {
  final t = strings ?? tr;
  if (p['connected'] != true) return null;
  final state = p['state'], errors = p['hms_errors'] as List? ?? [];
  final messages = errors
      .map((e) => [e['description'], e['message'], e['title']].join(' '))
      .join(' ')
      .toLowerCase();
  if (p['filament_runout'] == true ||
      RegExp(
        'run[ -]?out|ran out|закінчився філамент|філамент закінчився|відсутній філамент',
      ).hasMatch(messages)) {
    return t.msgOutOfFilament;
  }
  if (state == 'FAILED' || state == 'ERROR') return t.msgPrintError;
  if (state == 'PAUSE') return t.msgPrintPaused;
  if (canReview(p) || state == 'FINISH') return t.msgPrintFinished;
  if (errors.isNotEmpty) return t.msgHMSAlert;
  return null;
}

bool reporting = false;
String? operatorEvent(
  Json p,
  int minutes,
  bool offline, {
  AppLocalizations? strings,
}) {
  final t = strings ?? tr;
  if (p['connected'] != true) return offline ? t.msgDisconnected : null;
  final direct = event(p, strings: t);
  if (direct != null) return direct;
  final left = p['remaining_time'];
  if (p['state'] == 'RUNNING' && left is num && left > 0 && left <= minutes) {
    return t.msgFinishingInMin((minutes).toString());
  }
  return null;
}

String? lastSignature;
Future<void> report(BamDude api, List<Json> rows) async {
  if (!Platform.isAndroid || reporting || rows.isEmpty) return;
  final stamp = DateTime.now().toString().substring(5, 16);
  final summary = jsonEncode([
    stamp,
    language.value.languageCode,
    for (final p in rows)
      [
        p['id'],
        p['connected'],
        p['state'],
        p['current_archive_id'],
        p['subtask_name'],
        p['filament_runout'],
        p['remaining_time'],
        p['awaiting_plate_clear'],
        p['hms_errors'],
      ],
  ]);
  if (lastSignature == summary) return;
  lastSignature = null;
  reporting = true;
  try {
    final current = Map<String, dynamic>.from(
      jsonDecode(await vault.read(key: 'events') ?? '{}'),
    );
    final enabled = await vault.read(key: alertKey) == 'true',
        photos = enabled && await vault.read(key: photoKey) == 'true';
    final threshold = int.tryParse(await vault.read(key: readyKey) ?? '') ?? 0;
    final eta = int.tryParse(await vault.read(key: etaKey) ?? '') ?? 0;
    final offline = await vault.read(key: offlineKey) == 'true';
    final previous = current['ready'];
    int running = 0, attention = 0, ready = 0;
    for (final p in rows) {
      final kind = operatorEvent(p, eta, offline);
      if (p['connected'] == true && p['state'] == 'RUNNING') running++;
      if (canReview(p)) {
        ready++;
      } else if (event(p) != null && kind != tr.msgPrintFinished) {
        attention++;
      }
    }
    try {
      await HomeWidget.saveWidgetData<String>(
        'summary',
        tr.msgPrintingReadyAlertsUpdated(
          (running).toString(),
          (ready).toString(),
          (attention).toString(),
          (stamp).toString(),
        ),
      );
      await HomeWidget.updateWidget(androidName: 'FarmWidget');
    } catch (_) {
      // A launcher failure must not prevent notification delivery.
    }
    bool complete = true;
    Future<void> persist() =>
        vault.write(key: 'events', value: jsonEncode(current));
    if (enabled &&
        threshold > 0 &&
        previous is int &&
        previous < threshold &&
        ready >= threshold) {
      if (await vault.read(key: alertKey) != 'true') return;
      try {
        await notifications.show(
          id: -80,
          title: tr.msgTimeForARound,
          body: tr.msgReadyToCollect((ready).toString()),
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              'farm_events',
              tr.msgFarmEvents,
              importance: Importance.high,
              visibility: NotificationVisibility.private,
            ),
          ),
        );
        current['ready'] = ready;
        await persist();
      } catch (_) {
        complete = false;
      }
    } else {
      current['ready'] = ready;
    }
    final delivered = await notifyPrinters(
      rows,
      current,
      enabled: enabled,
      eta: eta,
      offline: offline,
      persist: persist,
      show: (p) async {
        var title = operatorEvent(p, eta, offline);
        if (p['connected'] == true &&
            (p['hms_errors'] as List?)?.isNotEmpty == true) {
          try {
            final descriptions = await api.hms(p['id']);
            title = event({
              ...p,
              'hms_errors': [
                for (final e in asRows(p['hms_errors']))
                  {
                    ...e,
                    'description':
                        descriptions[e['full_code']] ??
                        descriptions[hmsCode(e)] ??
                        e['description'],
                  },
              ],
            });
          } catch (_) {}
        }
        BigPictureStyleInformation? style;
        if (photos &&
            p['connected'] == true &&
            p['connector_identity'] != null) {
          try {
            final image = await api
                .picture(p['id'], p['connector_identity'], camera: true)
                .timeout(const Duration(seconds: 5));
            if (image.isNotEmpty && image.length < 1800000) {
              style = BigPictureStyleInformation(ByteArrayAndroidBitmap(image));
            }
          } catch (_) {}
        }
        if (await vault.read(key: alertKey) != 'true') return false;
        await notifications.show(
          id: p['id'],
          title: '${p["name"]} · $title',
          body: p['subtask_name'] ?? tr.msgCheckPrinterStatus,
          payload: '${p["id"]}',
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              'farm_events',
              tr.msgFarmEvents,
              importance: Importance.high,
              visibility: NotificationVisibility.private,
              styleInformation: style,
              actions: [
                AndroidNotificationAction(
                  'open',
                  tr.msgPrinter,
                  showsUserInterface: true,
                ),
                if (canReview(p))
                  AndroidNotificationAction(
                    'review',
                    tr.msgCollectDefects,
                    showsUserInterface: true,
                  ),
              ],
            ),
          ),
        );
        return true;
      },
    );
    if (delivered && complete) lastSignature = summary;
  } catch (_) {
    /* Notification failures must not block printer refresh. */
  } finally {
    reporting = false;
  }
}

// Keep the last print event through a disconnect. A device coming back with
// the same completed job must not trigger a second collection alert.
Future<bool> notifyPrinters(
  List<Json> rows,
  Json current, {
  required bool enabled,
  required int eta,
  required bool offline,
  required Future<bool> Function(Json) show,
  required Future<void> Function() persist,
}) async {
  var complete = true;
  for (final p in rows) {
    final id = p['id'].toString();
    final link = 'offline:$id';
    final disconnected = p['connected'] != true;
    final known = current.containsKey(id) || current.containsKey(link);
    final key = disconnected ? link : id;
    final kind = operatorEvent(p, eta, offline, strings: signatureMessages);
    final signature = disconnected
        ? true
        : kind == null
        ? ''
        : jsonEncode([kind, p['current_archive_id'], p['subtask_name']]);
    final pending =
        enabled && known && kind != null && current[key] != signature;
    if (pending) {
      try {
        if (!await show(p)) return false;
      } catch (_) {
        complete = false;
        continue;
      }
    }
    if (!disconnected) current.remove(link);
    current[key] = signature;
    // Persist each successful delivery before fetching the next photo.
    if (pending) await persist();
  }
  await persist();
  return complete;
}
