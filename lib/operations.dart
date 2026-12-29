part of 'bamdude.dart';

typedef QueueData = ({
  List<Json> queues,
  List<Json> jobs,
  List<Json> auto,
  List<Json> forecast,
  List<String> missing,
});
typedef Inventory = ({bool remote, List<Json> spools, List<Json> links});
typedef Label = ({int id, String key});
typedef Active = bool Function();

FarmError get changed =>
    FarmError(tr.msgDataChangedRefreshTheListAndCheck, 409);
List<Json> asRows(dynamic v) => (v as List).cast<Json>().toList();

Label? spoolLabel(String input) {
  final url = Uri.tryParse(input.trim());
  if (url == null ||
      !['https', 'http'].contains(url.scheme) ||
      url.host.isEmpty ||
      !url.path.endsWith('/inventory')) {
    return null;
  }
  final q = url.queryParametersAll;
  if (['spool', 'src', 'v', 'key'].any((k) => q[k]?.length != 1)) return null;
  final id = q['spool']!.single, key = q['key']!.single;
  if (q['src']!.single != 'local' ||
      q['v']!.single != '2' ||
      !RegExp(r'^[1-9][0-9]*$').hasMatch(id) ||
      !RegExp(r'^[0-9a-f]{32}$').hasMatch(key)) {
    return null;
  }
  final n = int.tryParse(id);
  return n == null || n > 9007199254740991 ? null : (id: n, key: key);
}

bool fieldsMatch(Json a, Json b, List<String> fields) =>
    fields.every((k) => a[k] == b[k]);
bool sameRow(Json a, Json b) => fieldsMatch(a, b, const [
  'id',
  'printer_id',
  'queue_id',
  'status',
  'archive_id',
  'library_file_id',
  'batch_id',
  'position',
  'manual_start',
  'created_at',
  'plate_id',
  'project_id',
  'scheduled_time',
  'updated_at',
]);
bool samePrinter(Json a, Json b) =>
    a['connector_identity'] != null &&
    fieldsMatch(a, b, const ['id', 'name', 'connector_identity']);
bool slotWritable(Json p) =>
    p['connected'] == true &&
    p['awaiting_plate_clear'] != true &&
    ['IDLE', 'FINISH'].contains(p['state']) &&
    p['connector_identity'] != null;
bool sliced(Json meta, Json plate) =>
    meta['has_gcode'] != false &&
    plate['index'] is int &&
    ((plate['print_time_seconds'] ?? 0) > 0 ||
        (plate['total_layers'] ?? 0) > 0);
String _model(Object? name) => (name ?? '')
    .toString()
    .trim()
    .toLowerCase()
    .replaceFirst(RegExp(r'^bambu\s*lab\s*'), '')
    .replaceFirst(RegExp(r'\s+[0-9]+[.,][0-9]+\s*(?:mm\s*)?nozzle.*$'), '')
    .replaceAll(' ', '')
    .replaceFirst(RegExp(r'^a1m$'), 'a1mini')
    .replaceFirst(RegExp(r'^x1carbon$'), 'x1c');

String? embeddedModel(Json source) {
  final model = _model(source['embedded_printer']);
  // User-defined preset names are not necessarily printer models.
  return RegExp(r'^(?:a1mini|a1|p1[ps]|p2s|x1[ce]?|h2[ds]|h2c)$')
          .hasMatch(model)
      ? model
      : null;
}

bool profileConflict(Json source) {
  final embedded = embeddedModel(source);
  final sliced = _model(source['sliced_for_model']);
  return embedded != null && sliced.isNotEmpty && sliced != embedded;
}

String profileModel(Json source) => _model(source['sliced_for_model']).isEmpty
    ? embeddedModel(source) ?? ''
    : _model(source['sliced_for_model']);
bool matchesModel(Json source, Json queue) {
  final model = profileModel(source);
  return !profileConflict(source) &&
      (model.isEmpty || model == _model(queue['printer_model']));
}

class DispatchFailure extends FarmError {
  final Set<int> deselect;
  DispatchFailure(super.message, this.deselect);
}

String sourceName(Json a) =>
    [
      a['label'],
      a['archive_name'],
      a['library_file_name'],
      a['print_name'],
      a['filename'],
    ].whereType<String>().where((v) => v.trim().isNotEmpty).firstOrNull ??
    tr.msgJob((a['id']).toString());

extension Operations on BamDude {
  Future<dynamic> _send(
    String path,
    Active active, {
    String method = 'POST',
    Json? body,
  }) async {
    if (!active()) throw changed;
    final clock = Stopwatch()..start();
    try {
      final result = await _request(
        path,
        method: method,
        body: body,
        active: () => active() && clock.elapsed.inSeconds < 6,
      ).timeout(const Duration(seconds: 30));
      if (result is Json && result['success'] == false) {
        throw FarmError(tr.msgActionDenied, 409);
      }
      return result;
    } catch (e) {
      if (e is FarmError && (e.status ?? 500) < 500) rethrow;
      throw FarmError(tr.msgOutcomeUnknownCheckTheServerBeforeRetrying);
    }
  }

  Future<List<Json>> queues() async => asRows(await readPath('queues/'));
  Future<List<Json>> pendingJobs() async =>
      asRows(await readPath('queue/?status=pending,printing,skipped,failed'));
  Future<List<Json>> autoJobs() async =>
      asRows(await readPath('auto-queue/?status=pending,failed'));
  Future<QueueData> board() async {
    final missing = <String>[];
    Future<List<Json>> optional(String what, Future<List<Json>> fetch) async {
      try {
        return await fetch;
      } catch (_) {
        missing.add(what);
        return [];
      }
    }

    final parts = await Future.wait([
      queues(),
      pendingJobs(),
      optional(tr.msgAutoQueue93, autoJobs()),
      optional(
        tr.msgForecast,
        readPath('queue/forecast').then((v) => asRows(v['printers'])),
      ),
    ]);
    return (
      queues: parts[0],
      jobs: parts[1],
      auto: parts[2],
      forecast: parts[3],
      missing: missing,
    );
  }

  Future<Json> issues(int id, [int? cursor]) async => await _get(
    'queue/issues?queue_id=$id&limit=25${cursor == null ? "" : "&cursor=$cursor"}',
  ) as Json;
  Future<void> checkQueue(Json queue) async {
    final now = (await queues())
        .where((q) => q['id'] == queue['id'])
        .singleOrNull;
    if (now == null ||
        !fieldsMatch(queue, now, [
          'printer_id',
          'printer_name',
          'printer_model',
          'is_paused',
          'auto_distribute_eligible',
          'current_item_id',
          'pending_count',
        ])) {
      throw changed;
    }
  }

  Future<void> toggleQueue(Json q, bool distribution, Active active) async {
    await checkQueue(q);
    final key = distribution ? 'auto_distribute_eligible' : 'is_paused';
    if (q[key] is! bool) throw changed;
    final result = await _send(
      'queues/${q['id']}',
      active,
      method: 'PATCH',
      body: {key: q[key] != true},
    );
    if (result[key] != (q[key] != true)) {
      throw FarmError(tr.msgChangeUnconfirmedRefreshTheQueue);
    }
  }

  Future<void> queueAction(
    Json item,
    bool auto,
    String action,
    Active active, {
    Json? moveTo,
    List<Json>? order,
  }) async {
    final id = item['id'] as int;
    if (id <= 0) throw changed;
    final path = '${auto ? "auto-queue" : "queue"}/$id';
    if (moveTo != null) {
      if (!matchesModel(item, moveTo)) {
        throw FarmError(tr.msgProfileDoesNotMatchThePrinterModel, 409);
      }
      await checkQueue(moveTo);
    }
    final current = await _get(path) as Json;
    if (!sameRow(current, item)) throw changed;
    final status = item['status'];
    if (action == 'delete' &&
        ['pending', 'skipped', 'failed', 'cancelled'].contains(status)) {
      await _send(path, active, method: 'DELETE');
    } else if (action == 'clone') {
      await _send('$path/clone${auto ? "" : "?scope=single"}', active);
    } else if (action == 'retry' && ['failed', 'cancelled'].contains(status)) {
      await _send('$path/retry', active);
    } else if (action == 'move' &&
        !auto &&
        moveTo != null &&
        status == 'pending') {
      await _send(
        path,
        active,
        method: 'PATCH',
        body: {'queue_id': moveTo['id']},
      );
    } else if (['up', 'down'].contains(action) && status == 'pending') {
      if (!auto) {
        await _send('$path/reorder?direction=$action', active);
        return;
      }
      final fresh = sortedPending(await autoJobs());
      if (order == null ||
          order.length != fresh.length ||
          !fresh.indexed.every((e) => sameRow(e.$2, order[e.$1]))) {
        throw changed;
      }
      final idx = fresh.indexWhere((v) => v['id'] == id);
      final j = idx + (action == 'up' ? -1 : 1);
      if (idx < 0 || j < 0 || j >= fresh.length) throw changed;
      final ids = fresh.map((e) => e['id']).toList();
      ids[idx] = ids[j];
      ids[j] = id;
      await _send(
        'auto-queue/reorder',
        active,
        body: {
          'items': [
            for (final e in fresh.indexed)
              {'id': ids[e.$1], 'position': e.$2['position']},
          ],
        },
      );
    } else if (auto && action == 'assign-now' && status == 'pending') {
      final result = await _send('$path/$action', active);
      if (result['status'] == 'pending') {
        throw FarmError(tr.msgNoPrinterAvailableTheJobRemainsIn, 409);
      }
    } else if (!auto &&
        ((action == 'start' &&
                status == 'pending' &&
                item['manual_start'] == true) ||
            (action == 'skip' && status == 'pending') ||
            (action == 'unskip' && status == 'skipped'))) {
      await _send('$path/$action', active);
    } else {
      throw changed;
    }
  }

  Future<String> balance(List<Json> items, Active active) async {
    final current = sortedPending(await autoJobs());
    if (items.isEmpty || items.any((a) => !current.any((b) => sameRow(a, b)))) {
      throw changed;
    }
    int moved = 0, skipped = 0;
    for (int i = 0; i < items.length; i += 64) {
      try {
        final v = await _send(
          'auto-queue/rebalance',
          active,
          body: {
            'item_ids': items.skip(i).take(64).map((e) => e['id']).toList(),
          },
        );
        moved += v['converted'] as int;
        skipped += (v['skipped'] as List).length;
      } catch (e) {
        if (i == 0) rethrow;
        throw FarmError(
          tr.msgProcessed((i).toString(), (explain(e)).toString()),
        );
      }
    }
    return tr.msgReassignedSkipped((moved).toString(), (skipped).toString());
  }

  Future<SlotAssignments> fullSpoolOffers(int id) async {
    final path = 'inventory/assignments/next-full/$id';
    final offers = <(int, int), Json>{};
    for (final row in asRows(await _get(path))) {
      final key = (row['ams_id'] as int, row['tray_id'] as int);
      if (offers.containsKey(key) ||
          row['group'] is! Json ||
          !row.containsKey('previous_spool_id')) {
        throw const FormatException();
      }
      offers[key] = row;
    }
    return offers;
  }

  Future<String> confirmFullSpool(
    Json printer,
    Json offer,
    Active active,
  ) async {
    final id = printer['id'] as int;
    final slot = (offer['ams_id'] as int, offer['tray_id'] as int);
    final target = offer['spool_id'];
    if (target is! int || offer['preview_token'] is! String || !active()) {
      throw changed;
    }
    final p = (await statuses([id])).single;
    if (!samePrinter(printer, p) ||
        !sameJob(printer, p) ||
        p['connected'] != true) {
      throw changed;
    }
    FarmError? conflict;
    bool? configured;
    try {
      final answer = await _send(
        'inventory/assignments/next-full/$id',
        active,
        body: {
          'ams_id': slot.$1,
          'tray_id': slot.$2,
          'spool_id': target,
          'preview_token': offer['preview_token'],
        },
      );
      if (answer is! Json || answer['spool_id'] != target) {
        throw FarmError(tr.msgAssignmentUnconfirmedRefreshInventory);
      }
      if (answer['configured'] is bool) configured = answer['configured'];
    } on FarmError catch (e) {
      if (e.status != 409 || e.reason != 'stock_choice_changed') rethrow;
      conflict = e;
    }
    int? current;
    try {
      current = (await assignments(id))[slot]?['spool_id'] as int?;
    } catch (_) {
      throw FarmError(tr.msgAssignmentUnconfirmedRefreshInventory);
    }
    if (conflict != null) {
      if (current != null && current != offer['previous_spool_id']) {
        return '${tr.currentFullSpool} #$current';
      }
      throw conflict;
    }
    if (current != target) {
      throw FarmError(tr.msgAssignmentUnconfirmedRefreshInventory);
    }
    final assigned = '${tr.fullSpoolAssigned} #$target';
    return switch (configured) {
      true => '$assigned. ${tr.spoolProfileSent}',
      false => '$assigned. ${tr.spoolProfileDeferred}',
      null => assigned, // Older servers report only the assignment.
    };
  }

  Future<Inventory> inventory() async {
    final mode = await _get('spoolman/status');
    final remote = mode['enabled'];
    if (remote is! bool || remote && mode['connected'] != true) {
      throw FarmError(tr.msgCouldNotDetermineWhichInventoryIsAvailable);
    }
    final data = await Future.wait([
      _get(
        '${remote ? "spoolman/" : ""}inventory/spools?include_archived=false',
      ),
      _get(
        remote
            ? 'spoolman/inventory/slot-assignments/all'
            : 'inventory/assignments',
      ),
    ]);
    return (
      remote: remote,
      spools: asRows(data.first)
          .where((s) => s['archived_at'] == null)
          .toList(),
      links: asRows(data.last),
    );
  }

  Future<Json> scanLabel(Label l) async =>
      await _get('inventory/spools/${l.id}?label_key=${l.key}') as Json;
  Future<void> setSlot(
    Json printer,
    int unit,
    int slot,
    Json? before,
    Json? spool,
    bool remote,
    Active active, {
    Label? label,
  }) async {
    final id = printer['id'] as int;
    final inv = await inventory();
    if (inv.remote != remote) throw changed;
    final old = inv.links
        .where(
          (e) =>
              e['printer_id'] == id &&
              e['ams_id'] == unit &&
              e['tray_id'] == slot,
        )
        .singleOrNull;
    final key = remote ? 'spoolman_spool_id' : 'spool_id';
    if (before?[key] != old?[key] || before?['id'] != old?['id']) throw changed;
    if (spool != null) {
      if (label != null && label.id != spool['id']) throw changed;
      if (!inv.spools.any(
            (s) => fieldsMatch(s, spool, [
              'id',
              'material',
              'rgba',
              'brand',
              'label_weight',
            ]),
          ) ||
          inv.links.any((e) => e[key] == spool['id'])) {
        throw changed;
      }
    }
    final p = (await statuses([id])).single;
    if (!slotWritable(p) || !samePrinter(printer, p) || !sameJob(printer, p)) {
      throw changed;
    }
    if (unit != 255 &&
        !asRows(p['ams'] ?? []).any(
          (u) =>
              u['id'] == unit &&
              asRows(u['tray'] ?? u['trays'] ?? []).any((t) => t['id'] == slot),
        )) {
      throw changed;
    }
    if (spool == null) {
      if (old == null) throw changed;
      await _send(
        remote
            ? 'spoolman/inventory/slot-assignments/${old[key]}'
            : 'inventory/assignments/$id/$unit/$slot',
        active,
        method: 'DELETE',
      );
    } else {
      await _send(
        remote
            ? 'spoolman/inventory/slot-assignments'
            : 'inventory/assignments',
        active,
        body: {
          key: spool['id'],
          'printer_id': id,
          'ams_id': unit,
          'tray_id': slot,
          if (label != null) 'label_key': label.key,
        },
      );
    }
    try {
      final after = await assignments(id);
      if (after[(unit, slot)]?[key] == spool?['id']) return;
    } catch (_) {
      // The write completed. The inventory read cannot confirm its outcome.
    }
    throw FarmError(tr.msgAssignmentUnconfirmedRefreshInventory);
  }

  Future<List<Json>> libraryFolders() async =>
      asRows(await _get('library/folders'));

  Future<Json> catalog(
    bool lib,
    int page,
    String query, {
    int? folderId,
  }) async {
    final params = {
      'page': '$page',
      'per_page': '30',
      if (lib && query.isEmpty && folderId != null) 'folder_id': '$folderId',
      if (lib && folderId == null && query.isEmpty) 'include_root': 'true',
      if (lib && query.isNotEmpty) 'include_root': 'false',
      if (query.isNotEmpty) (lib ? 'q' : 'search'): query,
    };
    final url = Uri(
      path: lib ? 'library/files/' : 'archives/',
      queryParameters: params,
    );
    return await _get(url.toString()) as Json;
  }

  Future<Json> plates(bool lib, int id) async =>
      await _get('${lib ? "library/files" : "archives"}/$id/plates') as Json;
  Future<Uint8List> thumb(bool lib, int id) async => await _get(
    '${lib ? "library/files" : "archives"}/$id/thumbnail',
    image: true,
  ) as Uint8List;

  // 0.7.5 requires explicit events. Mirror the web dialog's per-model
  // preference, including an opt-out, before falling back to both events.
  Future<Json> _swapOptions(String model) async {
    const defaults = ['swap_mode_start', 'swap_mode_change_table'];
    if (model.trim().isEmpty ||
        model == '.' ||
        model == '..' ||
        model.contains('/')) {
      throw changed;
    }
    final pref = await _get(
      'print-option-preferences/${Uri.encodeComponent(model)}',
    );
    if (pref == null) {
      return {'execute_swap_macros': true, 'swap_macro_events': defaults};
    }
    if (pref is! Json ||
        pref['printer_model'] != model ||
        pref['options'] is! Json) {
      throw changed;
    }
    final swap = pref['options']['swap_macros'];
    if (swap is! Json || swap['execute'] is! bool) throw changed;
    if (swap['execute'] == false) return {'execute_swap_macros': false};
    final events = swap['events'];
    if (events is! List ||
        !events.every(defaults.contains) ||
        events.toSet().length != events.length) {
      throw changed;
    }
    return {
      'execute_swap_macros': events.isNotEmpty,
      if (events.isNotEmpty) 'swap_macro_events': events,
    };
  }

  Future<Set<int>> swapPrinters() async {
    try {
      return {
        for (final printer in asRows(await readPath('printers/')))
          if (printer['swap_mode_enabled'] == true) printer['id'] as int,
      };
    } on FarmError catch (e) {
      // A queue-only account can still defer to server-side defaults.
      if (e.status == 403) return {};
      rethrow;
    }
  }

  Future<void> enqueue(
    Json file,
    bool lib,
    int plate,
    List<Json> targets,
    int quantity,
    bool manual,
    bool ams,
    Active active,
  ) async {
    if (quantity < 1 || quantity > 999) throw changed;
    final id = file['id'] as int;
    final now = await _get('${lib ? "library/files" : "archives"}/$id') as Json;
    if (!fieldsMatch(file, now, ['id', 'filename', 'file_size']) ||
        file['content_hash'] != null &&
            now['content_hash'] != file['content_hash']) {
      throw changed;
    }
    final meta = await plates(lib, id);
    final profile = {
      ...file,
      ...now,
      'embedded_printer': meta['embedded_printer'],
    };
    if (profileConflict(profile) ||
        (file.containsKey('embedded_printer') &&
            file['embedded_printer'] != meta['embedded_printer']) ||
        targets.any((q) => !matchesModel(profile, q)) ||
        !asRows(meta['plates'])
            .any((e) => e['index'] == plate && sliced(meta, e))) {
      throw changed;
    }
    final swapIds = targets.isEmpty ? const <int>{} : await swapPrinters();
    final options = <String, Json>{};
    for (final q in targets) {
      final swap = swapIds.contains(q['printer_id']);
      if (q.containsKey('swap_mode_enabled') &&
          q['swap_mode_enabled'] != swap) {
        throw changed;
      }
      if (swap) {
        final model = q['printer_model'];
        if (model is! String) throw changed;
        options[model] ??= await _swapOptions(model);
      }
    }
    String name(Json q) => q['printer_name']?.toString() ?? tr.msgAutoQueue93;
    final accepted = <Json>[];
    for (final q in targets.isEmpty ? <Json>[{}] : targets) {
      var submitting = false;
      try {
        if (q.isNotEmpty) await checkQueue(q);
        if (!active()) throw changed;
        submitting = true;
        await _send(
          q.isEmpty ? 'auto-queue/' : 'queue/',
          active,
          body: {
            (lib ? 'library_file_id' : 'archive_id'): id,
            'plate_id': plate,
            if (q.isNotEmpty) 'queue_id': q['id'],
            'manual_start': manual,
            'use_ams': ams,
            'quantity': quantity,
            if (q.isNotEmpty && swapIds.contains(q['printer_id']))
              ...options[q['printer_model']]!,
            'auto_off_after': false,
          },
        );
        accepted.add(q);
      } catch (e) {
        final uncertain =
            submitting &&
            !(e is FarmError && e.status != null && e.status! < 500);
        final rest = targets.skip(accepted.length + 1);
        final state = !submitting
            ? tr.queueUnsent
            : uncertain
            ? tr.queueUncertain
            : tr.queueRejected;
        throw DispatchFailure(
          [
            if (accepted.isNotEmpty)
              '${tr.queueAccepted} · ${accepted.map(name).join(", ")}',
            '$state · ${name(q)}',
            if (rest.isNotEmpty)
              '${tr.queueUnsent} · ${rest.map(name).join(", ")}',
            explain(e),
            if (accepted.isNotEmpty) tr.queueRetryHint,
          ].join('\n'),
          {
            for (final a in accepted) a['id'] as int,
            if (uncertain && q.isNotEmpty) q['id'] as int,
          },
        );
      }
    }
  }
}

List<Json> sortedPending(List<Json> items) =>
    items.where((e) => e['status'] == 'pending').toList()
      ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
