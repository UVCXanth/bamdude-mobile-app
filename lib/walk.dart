import 'language.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'bamdude.dart';
import 'actions.dart' show perform;
import 'main.dart' show mint, dim, amber;
import 'plate.dart';
import 'review.dart';

String routeKey(BamDude api) =>
    'walk.${base64Url.encode(utf8.encode(api.server.origin))}';

List<Json> rackOrder(List<Json> rows, List<int> ids) {
  final positions = {for (final (index, id) in ids.indexed) id: index};
  return rows.toList()..sort((a, b) {
    final order = (positions[a['id']] ?? ids.length).compareTo(
      positions[b['id']] ?? ids.length,
    );
    return order != 0 ? order : compareNatural(a['name'], b['name']);
  });
}

class RackPage extends StatefulWidget {
  const RackPage(this.printers, {super.key});
  final List<Json> printers;
  @override
  State<RackPage> createState() => _RackPageState();
}

class _RackPageState extends State<RackPage> {
  late final rows = widget.printers.toList();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr.msgRoundOrder)),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.all(16),
            child: Text(tr.msgDragPrintersIntoRackOrderSavedOnly),
          ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: rows.length,
              onReorderItem: (from, to) => setState(() {
                rows.insert(to, rows.removeAt(from));
              }),
              itemBuilder: (_, i) => ListTile(
                key: ValueKey(rows[i]['id']),
                leading: Text('${i + 1}', style: const TextStyle(color: mint)),
                title: Text(rows[i]['name']),
                trailing: ReorderableDragStartListener(
                  index: i,
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Icon(Icons.drag_handle),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: FilledButton(
              onPressed: () => Navigator.pop(
                context,
                rows.map((p) => p['id'] as int).toList(),
              ),
              child: Text(tr.msgSaveOrder),
            ),
          ),
        ],
      ),
    ),
  );
}

class WalkPage extends StatefulWidget {
  const WalkPage({
    super.key,
    required this.api,
    required this.candidates,
    required this.current,
    required this.fresh,
    required this.record,
  });
  final BamDude api;
  final List<Json> candidates;
  final Json? Function(int) current;
  final ValueListenable<bool> fresh;
  final void Function(String) record;
  @override
  State<WalkPage> createState() => _WalkPageState();
}

class _WalkPageState extends State<WalkPage> {
  int index = 0,
      cleared = 0,
      good = 0,
      rejected = 0,
      ungraded = 0,
      changedElsewhere = 0;
  final skipped = <Json>[];
  final warnings = <String>[];
  WaitingPrint? plate;
  ({int id, WaitingPrint print, List<int> counts})? draft;
  String? error;
  int loadEpoch = 0;
  bool sending = false, stale = false;
  Future<Uint8List>? photo;
  Future<String>? next;
  Future<Json?>? queue;

  Future<Json?> readQueue(int id) async => (await widget.api.queues())
      .where((q) => q['printer_id'] == id)
      .singleOrNull;

  Future<void> pause(Json q) async {
    if (!valid || sending || q['is_paused'] != false) return;
    final id = row['id'] as int;
    final name = row['name'];
    final sent = await perform(
      context,
      tr.msgPauseQueue,
      tr.msgTheNextPrintWillWaitUntilYou((name).toString()),
      (active) async {
        bool ready() =>
            active() && valid && !sending && matches(widget.current(id));
        if (!ready() ||
            !matches((await widget.api.statuses([id])).singleOrNull)) {
          throw changed;
        }
        await widget.api.toggleQueue(q, false, ready);
        widget.record(tr.msgQueuePaused528((name).toString()));
        return tr.msgQueuePaused529;
      },
    );
    if (sent && mounted && !done && row['id'] == id) {
      setState(() {
        queue = readQueue(id);
      });
    }
  }

  late final candidates = widget.candidates.toList();
  Json get row => candidates[index];
  bool get done => index >= candidates.length;
  bool get valid => mounted && widget.fresh.value && !stale && !done;
  bool matches(Json? p) =>
      p != null &&
      canReview(p) &&
      samePrinter(row, p) &&
      (row['current_archive_id'] == null ||
          row['current_archive_id'] == p['current_archive_id']);
  @override
  void initState() {
    super.initState();
    widget.fresh.addListener(onFresh);
    load();
  }

  @override
  void dispose() {
    widget.fresh.removeListener(onFresh);
    super.dispose();
  }

  void onFresh() {
    if (!widget.fresh.value) {
      loadEpoch++;
      stale = true;
    }
    setState(() {});
  }

  Future<String> upcoming(Json p) async {
    try {
      final jobs =
          (await widget.api.pendingJobs())
              .where(
                (j) => j['printer_id'] == p['id'] && j['status'] == 'pending',
              )
              .toList()
            ..sortBy<num>((j) => j['position'] ?? 0);
      if (jobs.isEmpty) return tr.msgPrinterQueueEmpty;
      final first = jobs.first;
      final duration = first['print_time_seconds'];
      return [
        tr.msgNextInQueue((sourceName(first)).toString()),
        [
          if (duration is num) tr.msgMin(((duration / 60).ceil()).toString()),
          if (first['filament_used_grams'] is num)
            tr.msgG((first['filament_used_grams'].ceil()).toString()),
          if (first['manual_start'] == true) tr.msgManualStart532,
        ].join(' · '),
      ].where((t) => t.isNotEmpty).join('\n');
    } catch (_) {
      return tr.msgQueueUnavailable;
    }
  }

  Future<void> load() async {
    final epoch = ++loadEpoch;
    setState(() {
      plate = null;
      photo = null;
      error = null;
      stale = !widget.fresh.value;
    });
    while (valid && loadEpoch == epoch) {
      final id = row['id'] as int;
      try {
        final current = (await widget.api.statuses([id])).singleOrNull;
        if (!valid || epoch != loadEpoch || id != row['id']) return;
        if (!matches(current)) {
          if (current == null || current['connected'] != true) {
            throw FarmError(tr.msgPrinterDisconnected534);
          }
          index++;
          changedElsewhere++;
          continue;
        }
        final w = await widget.api.waiting(id);
        if (!valid || epoch != loadEpoch || id != row['id']) return;
        if (w.gateToken == null ||
            (row['current_archive_id'] != null &&
                row['current_archive_id'] != w.archiveId)) {
          throw changed;
        }
        if (draft?.id != id || draft?.print.matches(w) != true) draft = null;
        setState(() {
          plate = w;
          next = upcoming(row);
          queue = readQueue(id);
        });
        return;
      } catch (e) {
        if (mounted && epoch == loadEpoch) setState(() => error = explain(e));
        return;
      }
    }
    if (mounted) setState(() {});
  }

  void skip() {
    if (sending || done) return;
    draft = null;
    skipped.add(row);
    index++;
    load();
  }

  Future<void> submit(List<int>? counts) async {
    if (sending || !valid || plate == null) return;
    final w = plate!;
    final id = row['id'] as int;
    final name = row['name'];
    setState(() => sending = true);
    bool active() => valid && matches(widget.current(id));
    try {
      if (!active() ||
          !matches((await widget.api.statuses([id])).singleOrNull)) {
        throw changed;
      }
      if (!active()) throw changed;
      final clearedPlate = await widget.api.clear(
        id,
        w,
        counts,
        active: active,
      );
      if (!mounted) return;
      if (clearedPlate.hasWarning) {
        warnings.add(name + clearedPlate.warning);
      }
      draft = null;
      cleared++;
      if (counts == null) {
        ungraded++;
      } else {
        final total = w.parts.isEmpty
            ? w.quantity
            : w.parts.map((e) => e.quantity).sum;
        rejected += counts.sum;
        good += total - counts.sum;
      }
      widget.record(
        tr.msgPlateCleared536(
              (name).toString(),
              (counts == null
                      ? tr.msgUngraded
                      : tr.msgDefects((counts.sum).toString()))
                  .toString(),
            ) +
            clearedPlate.warning,
      );
      index++;
      setState(() => sending = false);
      if (clearedPlate.hasWarning && !done) {
        setState(() {
          plate = null;
          error = warnings.last;
        });
        return;
      }
      await load();
    } catch (e) {
      if (mounted) {
        setState(() {
          sending = false;
          error = explain(e);
          plate = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = plate;
    return PopScope(
      canPop: !sending,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            done
                ? tr.msgRoundComplete
                : tr.msgRound(
                    (index + 1).toString(),
                    (candidates.length).toString(),
                  ),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LinearProgressIndicator(
                    value: sending
                        ? null
                        : done
                        ? 1.0
                        : index / candidates.length,
                  ),
                  if (done)
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(22),
                        children: [
                          const Icon(Icons.task_alt, size: 62, color: mint),
                          const SizedBox(height: 20),
                          Text(
                            tr.msgPlatesCleared((cleared).toString()),
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            tr.msgGoodDefectsUngradedPlates(
                              (good).toString(),
                              (rejected).toString(),
                              (ungraded).toString(),
                            ),
                          ),
                          if (changedElsewhere > 0)
                            Text(
                              tr.msgStatusChanged541(
                                (changedElsewhere).toString(),
                              ),
                            ),
                          for (final line in warnings)
                            Text(line, style: const TextStyle(color: amber)),
                          if (skipped.isNotEmpty) ...[
                            Text(
                              tr.msgSkipped542(
                                (skipped.map((e) => e["name"]).join(", "))
                                    .toString(),
                              ),
                            ),
                            OutlinedButton(
                              onPressed: () {
                                candidates.addAll(skipped);
                                skipped.clear();
                                load();
                              },
                              child: Text(tr.msgRevisitSkippedPlates),
                            ),
                          ],
                          FilledButton(
                            onPressed: () => Navigator.pop(context),
                            child: Text(tr.msgBackToFarm),
                          ),
                        ],
                      ),
                    )
                  else if (sending)
                    Expanded(child: Center(child: Text(tr.msgConfirming)))
                  else if (stale || error != null)
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Text(
                            row['name'],
                            style: const TextStyle(fontSize: 24),
                          ),
                          Text(
                            error ?? tr.msgStatusChangedCheckTheData,
                            style: const TextStyle(color: amber),
                          ),
                          FilledButton(
                            onPressed: widget.fresh.value ? load : null,
                            child: Text(tr.msgCheckServerStatus),
                          ),
                          TextButton(
                            onPressed: skip,
                            child: Text(tr.msgSkipPlate),
                          ),
                        ],
                      ),
                    )
                  else if (w == null)
                    const Expanded(
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else
                    Expanded(
                      child: Review(
                        key: ValueKey((row['id'], w.archiveId)),
                        name: row['name'],
                        print: w,
                        live: true,
                        draft: draft?.counts,
                        onDraft: (v) {
                          draft = v == null
                              ? null
                              : (id: row['id'] as int, print: w, counts: v);
                        },
                        onConfirm: submit,
                        onSkip: skip,
                        header: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FutureBuilder<String>(
                              future: next,
                              builder: (_, s) => Text(
                                s.data ?? tr.msgCheckingQueue,
                                style: const TextStyle(color: dim),
                              ),
                            ),
                            FutureBuilder<Json?>(
                              future: queue,
                              builder: (_, s) {
                                if (s.connectionState != ConnectionState.done) {
                                  return const SizedBox.shrink();
                                }
                                final q = s.data;
                                if (q == null || q['is_paused'] is! bool) {
                                  return Text(
                                    tr.msgQueueStatusUnknown,
                                    style: TextStyle(color: amber),
                                  );
                                }
                                if (q['is_paused'] == true) {
                                  return Text(
                                    tr.msgQueuePaused,
                                    style: TextStyle(color: amber),
                                  );
                                }
                                return TextButton.icon(
                                  onPressed: () => pause(q),
                                  icon: const Icon(Icons.pause_circle_outline),
                                  label: Text(tr.msgPauseQueue480),
                                );
                              },
                            ),
                            if (photo == null)
                              TextButton.icon(
                                onPressed: () => setState(
                                  () => photo = widget.api.picture(
                                    row['id'],
                                    row['connector_identity'],
                                    camera: true,
                                  ),
                                ),
                                icon: const Icon(Icons.camera_alt_outlined),
                                label: Text(tr.msgCameraSnapshot),
                              )
                            else
                              FutureBuilder<Uint8List>(
                                future: photo,
                                builder: (_, s) => s.hasData
                                    ? Image.memory(
                                        s.data!,
                                        height: 140,
                                        errorBuilder: (_, _, _) =>
                                            Text(tr.msgNoFrame),
                                      )
                                    : Text(
                                        s.hasError
                                            ? tr.msgFrameUnavailable465
                                            : tr.msgLoading,
                                      ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
