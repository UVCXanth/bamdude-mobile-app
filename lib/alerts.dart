import 'language.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:home_widget/home_widget.dart';
import 'package:workmanager/workmanager.dart';

import 'bamdude.dart';
import 'session.dart';

import 'package:synchronized/global_lock.dart';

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
const ownerKey = 'farm.alertOwner';
final _alertsLock = GlobalLock('bamdude_mobile_alerts_v1');
final requested = ValueNotifier<({int id, String owner, bool review})?>(null);
void handleTap(NotificationResponse r) {
  final parts = r.payload?.split(':');
  if (parts == null || parts.length != 2) return;
  final id = int.tryParse(parts.last);
  if (id != null) {
    requested.value = (
      id: id,
      owner: parts.first,
      review: r.actionId == 'review',
    );
  }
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
      final session = await readSession();
      if (session == null ||
          session['id'] == null ||
          await vault.read(key: bgKey) != 'true') {
        return true;
      }
      if (serverUrl(session['server']).scheme != 'https') return true;
      api = BamDude(session['server'])
        ..key = session['key']
        ..access = session['access']
        ..refresh = session['refresh'];
      bindSession(api, session['id']);
      final ids = await api.printers();
      final rows = await api.statuses(ids);
      if (rows.length == ids.length &&
          (await readSession())?['id'] == api.sessionId &&
          await vault.read(key: bgKey) == 'true') {
        await setupNotifications();
        await report(api, rows);
      }
    } catch (_) {
      /* Leave the last successful timestamp visible. */
    } finally {
      try {
        await api?.retrySessionWrite?.call();
      } catch (_) {}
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

Future<void> prepareAlerts(String id, {bool restoring = false}) async {
  if (!Platform.isAndroid) return;
  await _alertsLock.synchronized(() async {
    final owner = await vault.read(key: ownerKey);
    if (owner == id) return;
    // Retain preferences on upgrade, but never reuse an unscoped event history.
    await _clearAndroid(keepSettings: restoring && owner == null);
    await vault.write(key: ownerKey, value: id);
  });
}

Future<void> clearAndroid() async {
  if (!Platform.isAndroid) return;
  await _alertsLock.synchronized(() => _clearAndroid());
}

Future<void> _clearAndroid({bool keepSettings = false}) async {
  requested.value = null;
  lastSignature = null;
  for (final k in [
    ownerKey,
    if (!keepSettings) ...[
      bgKey,
      alertKey,
      photoKey,
      readyKey,
      etaKey,
      offlineKey,
    ],
    'events',
  ]) {
    await vault.delete(key: k);
  }
  // Revocation above is required. A missing plugin must not block sign-in.
  if (!keepSettings) {
    try {
      await Workmanager().cancelByUniqueName(task);
    } catch (_) {}
  }
  try {
    await notifications.cancelAll();
  } catch (_) {}
  try {
    await HomeWidget.saveWidgetData<String>('summary', tr.msgOpenApp);
    await HomeWidget.updateWidget(androidName: 'FarmWidget');
  } catch (_) {}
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

String alertBody(Json p) {
  final codes = <String>{
    for (final e in asRows(p['hms_errors'] ?? []))
      if ((e['full_code'] ?? '') != '')
        e['full_code'].toString()
      else
        hmsCode(e),
  };
  return [
    p['subtask_name'] ?? tr.msgCheckPrinterStatus,
    if (codes.isNotEmpty) "HMS ${(codes.toList()..sort()).join(', ')}",
  ].join(' · ');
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
  if (!Platform.isAndroid ||
      reporting ||
      rows.isEmpty ||
      api.sessionId == null) {
    return;
  }
  reporting = true;
  try {
    await _alertsLock.synchronized(() async {
      if (await vault.read(key: ownerKey) != api.sessionId) return;
      await _report(api, rows);
    }, timeout: const Duration(seconds: 15));
  } catch (_) {
    // Retry at the next refresh.
  } finally {
    reporting = false;
  }
}

Future<void> _report(BamDude api, List<Json> rows) async {
  final stamp = DateTime.now().toString().substring(5, 16);
  final summary = jsonEncode([
    stamp,
    api.sessionId,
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
          body: alertBody(p),
          payload: '${api.sessionId}:${p["id"]}',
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
    final codes = <String>{
      for (final e in asRows(p['hms_errors'] ?? []))
        if ((e['full_code'] ?? '') != '')
          e['full_code'].toString()
        else
          hmsCode(e),
    };
    final old = current[key];
    final previous = old is String && old.startsWith('[')
        ? jsonDecode(old) as List
        : const [];
    final sameName = previous.length >= 3 && previous[2] == p['subtask_name'];
    final archive = p['current_archive_id'];
    final sameJob =
        sameName &&
        (previous[1] == null || archive == null || previous[1] == archive);
    final sameKind = sameJob && previous[0] == kind;
    final newCode = codes
        .difference(
          previous.length > 3
              ? (previous[3] as List).cast<String>().toSet()
              : <String>{},
        )
        .isNotEmpty;
    final signature = disconnected
        ? true
        : kind == null
        ? ''
        : jsonEncode([
            kind,
            archive ?? (sameJob ? previous[1] : null),
            p['subtask_name'],
            codes.toList()..sort(),
          ]);
    final pending =
        enabled &&
        known &&
        kind != null &&
        (disconnected ? old != true : !sameKind || newCode);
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
