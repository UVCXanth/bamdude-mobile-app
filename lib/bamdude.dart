import 'language.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'plate.dart';

part 'operations.dart';

typedef Json = Map<String, dynamic>;
typedef SlotAssignments = Map<(int, int), Json>;

class FarmError implements Exception {
  final String message;
  final int? status;
  final String? reason;
  const FarmError(this.message, [this.status, this.reason]);
}

String explain(Object e) => switch (e) {
  FarmError() => e.message,
  HandshakeException() => tr.msgTLSVerificationFailedCheckTheCertificateAnd,
  TimeoutException() => tr.msgRequestTimedOutCheckYourNetworkOr,
  IOException() => tr.msgCannotReachTheServerCheckTheAddress,
  _ => tr.msgUnexpectedResponseCheckTheServerAndBamDude,
};

Uri serverUrl(String value) {
  final u = Uri.tryParse(value.trim());
  if (u == null ||
      !['http', 'https'].contains(u.scheme) ||
      u.host.isEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      u.userInfo.isNotEmpty ||
      u.port <= 0 ||
      u.port > 65535 ||
      (u.path.isNotEmpty && u.path != '/')) {
    throw FarmError(tr.msgEnterHttpOrHttpsFollowedByThe);
  }
  return Uri.parse(u.origin);
}

bool privateAddress(InternetAddress address) {
  final b = address.rawAddress;
  return b.length == 4
      ? b[0] == 10 ||
            // Shared address space (including Tailscale). Still requires trustLan.
            (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
            (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
            (b[0] == 192 && b[1] == 168)
      : (b[0] & 0xfe) == 0xfc;
}

class BamDude {
  final Uri server;
  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 18);
  String key = '', access = '', refresh = '';
  String? sessionId;
  Future<void> Function(Future<void> Function() renew)? synchronizeRenewal;
  Future<void>? _renewing;
  int _rotations = 0;
  Future<void> Function()? retrySessionWrite;
  BamDude(String url, {bool trustLan = false}) : server = serverUrl(url) {
    _http.findProxy = (_) => 'DIRECT';
    if (server.scheme == 'http') {
      if (!trustLan) {
        throw FarmError(tr.msgConfirmLocalHTTPAccess);
      }
      // Validate the actual address used by the socket, including DNS answers.
      _http.connectionFactory = (url, _, _) async {
        final addresses = await InternetAddress.lookup(url.host);
        final ip = addresses.where(privateAddress).firstOrNull;
        if (ip == null) {
          throw FarmError(tr.msgHTTPRequiresAPrivateAddressUseHTTPS);
        }
        return Socket.startConnect(ip, url.port);
      };
    }
  }
  void close() => _http.close(force: true);

  Future<dynamic> _request(
    String path, {
    Object? body,
    bool auth = true,
    bool Function()? active,
    String? identity,
    bool image = false,
    bool pdf = false,
    String? method,
  }) async {
    final uri = server.resolve('/api/v1/$path');
    if (uri.origin != server.origin || !uri.path.startsWith('/api/v1/')) {
      throw FarmError(tr.msgInvalidAPIPath);
    }
    final req = await _http.openUrl(
      method ?? (body == null ? 'GET' : 'POST'),
      uri,
    );
    if (active != null && !active()) {
      req.abort();
      throw FarmError(tr.msgStatusChangedActionCancelled, 409);
    }
    req.followRedirects = false;
    if (identity != null) {
      req.headers.set('X-BamDude-Printer-Identity', identity);
    }
    req.headers.set(
      HttpHeaders.acceptHeader,
      pdf
          ? 'application/pdf'
          : image
          ? 'image/*'
          : 'application/json',
    );
    if (auth) {
      if (key.isNotEmpty) {
        req.headers.set('X-API-Key', key);
      } else if (access.isNotEmpty) {
        req.headers.set('Authorization', 'Bearer $access');
      } else {
        req.abort();
        throw FarmError(tr.msgSignInAgain, 401);
      }
    }
    if (path == 'auth/refresh' || path == 'auth/logout') {
      if (refresh.isNotEmpty) {
        req.cookies.add(Cookie('bamdude_refresh', refresh));
      }
    }
    if (body is http.MultipartRequest) {
      final stream = body.finalize();
      req.headers.contentType = ContentType.parse(
        body.headers['content-type']!,
      );
      req.contentLength = body.contentLength;
      await req.addStream(stream);
    } else if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close();
    final code = res.statusCode;
    if (code < 200 || code >= 300) {
      final nextFull = path.startsWith('inventory/assignments/next-full/');
      if (code == 409 && method == 'POST' && (nextFull || path == 'queue/')) {
        // Only act on a typed conflict from its own endpoint.
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in res) {
          if (bytes.length + chunk.length > 8192) break;
          bytes.add(chunk);
        }
        try {
          final body = jsonDecode(utf8.decode(bytes.takeBytes()));
          final detail = body is Json ? body['detail'] : null;
          final reason = detail is Json ? detail['error'] : detail;
          if (path == 'queue/' &&
              detail is Json &&
              detail['code'] == 'swap_source_unknown') {
            throw FarmError(tr.swapSourceUnknown, code, 'swap_source_unknown');
          }
          if (nextFull && reason == 'stock_choice_changed') {
            final message = detail is Json ? detail['message'] : null;
            throw FarmError(
              message is String &&
                      message.trim().isNotEmpty &&
                      message.length <= 400
                  ? message
                  : tr.stockSlotChanged,
              code,
              'stock_choice_changed',
            );
          }
        } on FormatException {
          // Unknown conflict. Keep the general HTTP error below.
        }
      } else {
        await res.drain<void>();
      }
      throw FarmError(switch (code) {
        401 => tr.msgCheckYourCredentialsOrSignInAgain,
        403 => tr.msgYouDonTHavePermissionForThis,
        400 || 422 => tr.msgBamDudeRejectedTheRequestCheckTheFile,
        404 || 409 => tr.msgDataChangedOrTheRecordIsUnavailable,
        429 => tr.msgTooManyRequestsTryAgainLater,
        >= 300 && < 400 => tr.msgServerRedirectedTheRequestEnterTheFinal,
        _ => tr.msgServerErrorHTTP((code).toString()),
      }, code);
    }
    if (pdf) {
      if (res.headers.contentType?.mimeType != 'application/pdf') {
        await res.drain<void>();
        throw changed;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 32 * 1024 * 1024) {
          throw FarmError(tr.parcelPdf);
        }
        bytes.add(chunk);
      }
      final data = bytes.takeBytes();
      if (data.length < 5 || String.fromCharCodes(data.take(5)) != '%PDF-') {
        throw changed;
      }
      return data;
    }
    if (image) {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 8 * 1024 * 1024) {
          throw FarmError(tr.msgImageTooLarge);
        }
        bytes.add(chunk);
      }
      if (bytes.isEmpty) throw FarmError(tr.msgFrameUnavailable);
      return bytes.takeBytes();
    }
    final text = await res.transform(utf8.decoder).join();
    if (!auth) {
      for (final c in res.cookies) {
        if (c.name == 'bamdude_refresh') refresh = c.value;
      }
    }
    return text.isEmpty ? null : jsonDecode(text);
  }

  Future<dynamic> _call(String path, {Json? body, bool auth = true}) =>
      _request(
        path,
        body: body,
        auth: auth,
      ).timeout(const Duration(seconds: 14));

  Future<Json> login(Json input, {bool second = false}) async {
    final data = await _call(
      second ? 'auth/2fa/verify' : 'auth/login',
      body: input,
      auth: false,
    ) as Json;
    if (data['requires_2fa'] != true) access = data['access_token'] as String;
    return data;
  }

  Future<void> _renew() async {
    final data = await _call('auth/refresh', body: {}, auth: false);
    access = data['access_token'] as String;
    _rotations++;
  }

  Future<dynamic> _get(
    String path, {
    bool image = false,
    String? identity,
  }) async {
    Future<dynamic> read() => _request(
      path,
      image: image,
      identity: identity,
    ).timeout(Duration(seconds: image ? 20 : 14));
    // The worker's newer token may itself have expired. Allow one adoption
    // and one real rotation, exclusively on reads.
    final initial = _rotations;
    for (var attempt = 0; ; attempt++) {
      final sent = access;
      try {
        return await read();
      } on FarmError catch (e) {
        if (e.status != 401 ||
            refresh.isEmpty ||
            key.isNotEmpty ||
            attempt >= 2 ||
            (initial != _rotations && sent == access)) {
          rethrow;
        }
        if (sent == access) {
          await (_renewing ??= (synchronizeRenewal?.call(_renew) ?? _renew())
              .whenComplete(() => _renewing = null));
        }
      }
    }
  }

  Future<void> logout() async {
    if (access.isNotEmpty) await _call('auth/logout', body: {});
  }

  final _prefixes = <int, String>{};
  Future<List<int>> printers() async {
    final items = await _get('printers/') as List;
    _prefixes.clear();
    for (final p in items) {
      final sn = p['serial_number'];
      if (sn is String && sn.length >= 3) {
        _prefixes[p['id']] = sn.substring(0, 3).toUpperCase();
      }
    }
    return [for (final p in items) p['id'] as int];
  }

  Future<List<Json>> statuses(List<int> ids) async {
    final items = <Json>[];
    for (var i = 0; i < ids.length; i += 100) {
      final query = ids.skip(i).take(100).map((id) => 'ids=$id').join('&');
      final data = await _get('printers/status/batch?$query') as Json;
      for (final p in data.values.cast<Json>()) {
        if (p['id'] is! int ||
            p['name'] is! String ||
            p['connected'] is! bool) {
          throw const FormatException();
        }
        if (ids.contains(p['id'])) items.add(p);
      }
    }
    return items;
  }

  Future<WaitingPrint> waiting(int id) async =>
      WaitingPrint.fromJson(await _get('printers/$id/waiting-print') as Json);

  Future<WebSocket> events() async {
    final grant = await _call('auth/ws-token', body: {});
    final uri = server.replace(
      scheme: server.scheme == 'https' ? 'wss' : 'ws',
      path: '/api/v1/ws',
      queryParameters: {'token': grant['token'] as String},
    );
    final socket = await WebSocket.connect(uri.toString(), customClient: _http);
    return socket..pingInterval = const Duration(seconds: 15);
  }

  Future<SlotAssignments> assignments(int id) async {
    final mode = await _get('spoolman/status') as Json;
    if (mode['enabled'] is! bool) throw const FormatException();
    final remote = mode['enabled'] == true;
    if (remote && mode['connected'] != true) {
      throw FarmError(tr.msgSpoolmanUnavailable);
    }
    final path = remote
        ? 'spoolman/inventory/slot-assignments/all'
        : 'inventory/assignments';
    final rows = await _get('$path?printer_id=$id') as List;
    final slots = <(int, int), Json>{};
    for (final row in rows.cast<Json>()) {
      if (row['printer_id'] != id) continue;
      final slot = (row['ams_id'] as int, row['tray_id'] as int);
      if (slots.containsKey(slot)) throw const FormatException();
      slots[slot] = row;
    }
    if (remote) {
      // Only resolve the distinct spools assigned to this printer.
      final spools = <int, Json>{};
      for (final row in slots.values) {
        final spoolId = row['spoolman_spool_id'] as int;
        spools[spoolId] ??=
            await _get('spoolman/inventory/spools/$spoolId') as Json;
        if (spools[spoolId]!['id'] != spoolId) throw const FormatException();
        row['spool'] = spools[spoolId];
      }
    }
    return slots;
  }

  Future<List<Json>> queue(int id) async {
    final data = await _get('queue/?status=pending') as List;
    return data
        .cast<Json>()
        .where((q) => q['printer_id'] == id && q['status'] == 'pending')
        .toList()
      ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
  }

  Future<Json> hms(int id) async {
    final prefix = _prefixes[id];
    if (prefix == null) return {};
    final data = await _get(
      'hms/descriptions?device=${Uri.encodeQueryComponent(prefix)}&lang=${language.value.languageCode}',
    );
    return data['descriptions'] as Json;
  }

  Future<Json> dispatchPhoto(int order, Uint8List bytes, Active active) async {
    if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
      throw FarmError(tr.msgImageTooLarge);
    }
    final path = 'drukarmy/orders/$order/photos';
    final form = http.MultipartRequest('POST', server.resolve('/api/v1/$path'))
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: 'parcel.jpg'),
      );
    return await _request(
      path,
      body: form,
      active: active,
    ).timeout(const Duration(seconds: 60)) as Json;
  }

  Future<Uint8List> dispatchThumbnail(int id) async =>
      await _get('drukarmy/photos/$id?small=true', image: true) as Uint8List;

  Future<Uint8List> dispatchSheet(
    int issue,
    Json request,
    Active active,
  ) async => await _request(
    'nova-poshta/issues/$issue/sheet.pdf',
    body: request,
    pdf: true,
    active: active,
  ).timeout(const Duration(seconds: 60)) as Uint8List;

  Future<dynamic> readPath(String path, {String? identity}) =>
      _get(path, identity: identity);

  Future<dynamic> postPath(String path, Json body, {bool Function()? active}) =>
      _send(path, active ?? () => true, body: body);

  Future<dynamic> setOrderQuantity(
    int order,
    int line,
    int quantity,
    Active active,
  ) => _send(
    'projects/$order/lines/$line',
    active,
    method: 'PATCH',
    body: {'quantity': quantity},
  );

  Future<dynamic> recordParcelExpense(
    int issue,
    String operation,
    String? paid,
    Active active,
  ) => _send(
    'nova-poshta/issues/$issue/expense',
    active,
    method: 'PUT',
    body: {'operation': operation, 'paid_uah': paid},
  );

  Future<dynamic> postIds(
    String path,
    List<int> ids, {
    required String identity,
    required bool Function() active,
  }) => _request(
    path,
    body: ids,
    identity: identity,
    active: active,
  ).timeout(const Duration(seconds: 14));

  Future<Uint8List> plateTop(int id, String identity) async => await _get(
    'printers/$id/camera-cover?view=top',
    identity: identity,
    image: true,
  ) as Uint8List;

  Future<Uint8List> picture(
    int id,
    String? identity, {
    required bool camera,
  }) async => await _get(
    'printers/$id/${camera ? "camera/snapshot?poll=1200" : "camera-cover"}',
    identity: identity,
    image: true,
  ) as Uint8List;

  Future<void> control(
    Json printer,
    PrinterAction action, {
    required bool Function() active,
    String? heater,
    int? target,
    WaitingPrint? held,
  }) async {
    final changed = FarmError(tr.msgStatusOrJobChangedRefreshThePrinter, 409);
    final id = printer['id'] as int;
    if (!active() ||
        !allowed(printer, action, heater: heater, target: target)) {
      throw changed;
    }
    if (action == PrinterAction.repeat &&
        (held == null ||
            !held.repeatable ||
            !held.matches(await waiting(id)))) {
      throw changed;
    }
    final latest = (await statuses([id])).singleOrNull;
    if (latest == null ||
        !active() ||
        !sameJob(printer, latest) ||
        !allowed(latest, action, heater: heater, target: target) ||
        (action == PrinterAction.light &&
            latest['chamber_light'] != printer['chamber_light'])) {
      throw changed;
    }
    final path = switch (action) {
      PrinterAction.pause ||
      PrinterAction.resume ||
      PrinterAction.stop => 'print/${action.name}',
      PrinterAction.repeat => 'repeat-print',
      PrinterAction.light =>
        'chamber-light?on=${printer["chamber_light"] != true}',
      PrinterAction.heat =>
        'temperature?part=${heater == "nozzle_2" ? "nozzle" : heater}&target=$target&extruder_index=${heater == "nozzle_2" ? 1 : 0}',
    };
    final clock = Stopwatch()..start();
    try {
      final response = await _request(
        'printers/$id/$path',
        identity: printer['connector_identity'],
        body: action == PrinterAction.repeat ? held!.answer(null) : {},
        active: () => active() && clock.elapsed.inSeconds < 6,
      ).timeout(const Duration(seconds: 14));
      if (response['success'] != true) throw const FormatException();
    } catch (e) {
      if (e is FarmError && (e.status ?? 500) < 500) rethrow;
      throw FarmError(tr.msgOutcomeUnknownCheckThePrinterBeforeContinuing);
    }
  }

  Future<PlateClearResult> clear(
    int id,
    WaitingPrint held,
    List<int>? counts, {
    required bool Function() active,
  }) async {
    if (held.gateToken == null) {
      throw FarmError(tr.msgMissingWaitingPrintIDOpenBamDude);
    }
    final current = await waiting(id);
    if (!active() || !held.matches(current)) {
      throw FarmError(tr.msgDataChangedReopenThePrint);
    }
    final body = held.answer(counts);
    // A write must never be retried automatically, even after a timeout or 401.
    try {
      final deadline = Stopwatch()..start();
      final response = await _request(
        'printers/$id/clear-plate',
        body: body,
        active: () =>
            active() && deadline.elapsed < const Duration(seconds: 12),
      ).timeout(const Duration(seconds: 14));
      if (response['success'] != true) throw const FormatException();
      return PlateClearResult.fromJson(response);
    } catch (e) {
      if (e is FarmError && (e.status ?? 500) < 500) rethrow;
      throw FarmError(tr.msgOutcomeUnknownCheckThePlateAndArchive);
    }
  }
}

enum PrinterAction { pause, resume, stop, repeat, light, heat }

bool sameJob(Json a, Json b) => const [
  'id',
  'connector_identity',
  'name',
  'state',
  'current_archive_id',
  'subtask_name',
  'gcode_file',
  'awaiting_plate_clear',
].every((key) => a[key] == b[key]);

bool canReview(Json p) =>
    p['connected'] == true &&
    p['awaiting_plate_clear'] == true &&
    const ['IDLE', 'FINISH', 'FAILED'].contains(p['state']);

(int, int)? limits(Json p, String? heater) {
  if (!const ['nozzle', 'nozzle_2', 'bed', 'chamber'].contains(heater) ||
      p['temperatures']?[heater] is! num) {
    return null;
  }
  if (heater == 'chamber' && p['supports_chamber_heater'] != true) return null;
  final range =
      p['temperature_limits']?[heater == 'nozzle_2' ? 'nozzle' : heater];
  if (range is! List ||
      range.length != 2 ||
      range.first is! int ||
      range.last is! int ||
      range.first < 0 ||
      range.last < range.first) {
    return null;
  }
  return (range.first as int, range.last as int);
}

bool allowed(Json p, PrinterAction action, {String? heater, int? target}) {
  if (p['connected'] != true ||
      p['connector_identity'] is! String ||
      p['connector_identity'] == '') {
    return false;
  }
  final state = p['state'];
  final range = limits(p, heater);
  return switch (action) {
    PrinterAction.light =>
      p['has_chamber_light'] == true && p['chamber_light'] is bool,
    PrinterAction.pause => state == 'RUNNING',
    PrinterAction.resume => state == 'PAUSE',
    PrinterAction.stop => state == 'RUNNING' || state == 'PAUSE',
    PrinterAction.repeat => canReview(p) && p['repeat_available'] == true,
    PrinterAction.heat =>
      range != null &&
          target != null &&
          (target == 0 || (target >= range.$1 && target <= range.$2)) &&
          ['IDLE', 'FINISH'].contains(state) &&
          p['awaiting_plate_clear'] == false &&
          (p['hms_errors'] as List?)?.isEmpty == true,
  };
}
