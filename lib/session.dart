import 'dart:convert';
import 'dart:math';
import 'dart:io';

import 'package:synchronized/synchronized.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:synchronized/global_lock.dart';

import 'bamdude.dart';

const vault = FlutterSecureStorage();
const sessionKey = 'bamdude.session.v1';
// Only Android runs a second engine for periodic background work.
final _android = GlobalLock('bamdude_mobile_session_v1');
final _local = Lock();
Future<T> withSessionLock<T>(Future<T> Function() run) => Platform.isAndroid
    ? _android.synchronized(run, timeout: const Duration(seconds: 25))
    : _local.synchronized(run);

String newSessionId() {
  final random = Random.secure();
  return base64Url.encode(List.generate(16, (_) => random.nextInt(256)));
}

Future<Json?> readSession() async {
  final raw = await vault.read(key: sessionKey);
  return raw == null ? null : jsonDecode(raw) as Json;
}

// WorkManager runs in a different isolate. Read the latest credentials inside
// the lock, and never rotate another session or restore a deleted session.
void bindSession(BamDude api, String id) {
  api.sessionId = id;
  Future<Json> current() async {
    final saved = await readSession();
    if (saved == null ||
        saved['id'] != id ||
        saved['server'] != api.server.origin) {
      throw changed;
    }
    return saved;
  }

  Future<void> persist(Json saved) async {
    saved['access'] = api.access;
    saved['refresh'] = api.refresh;
    await vault.write(key: sessionKey, value: jsonEncode(saved));
    api.retrySessionWrite = null;
  }

  api.synchronizeRenewal = (renew) => withSessionLock(() async {
    final saved = await current();
    if (api.retrySessionWrite == null &&
        (saved['access'] != api.access || saved['refresh'] != api.refresh)) {
      api.access = saved['access'];
      api.refresh = saved['refresh'];
      return;
    }
    await renew();
    // Never replace a rotated token with the old pair after a failed write.
    api.retrySessionWrite = () => withSessionLock(() async {
      if (api.retrySessionWrite != null) await persist(await current());
    });
    try {
      await persist(saved);
    } catch (_) {
      // Preserve this successful read. The foreground reports persistence
      // failures separately, and both clients retry at the end of the poll.
    }
  });
}

Future<Json?> restoreSession() => withSessionLock(() async {
  final s = await readSession();
  if (s != null && s['id'] == null) {
    s['id'] = newSessionId();
    await vault.write(key: sessionKey, value: jsonEncode(s));
  }
  return s;
});

Future<void> forgetSession() =>
    withSessionLock(() => vault.delete(key: sessionKey));
