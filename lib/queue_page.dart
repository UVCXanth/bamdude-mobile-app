import 'language.dart';

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import 'actions.dart';
import 'bamdude.dart';
import 'main.dart' show panel, mint, dim, amber;

class QueuePage extends StatefulWidget {
  const QueuePage(this.api, this.rows, this.open, this.refresh, {super.key});
  final BamDude api;
  final List<Json> rows;
  final Future<void> Function(Json) open;
  final Future<void> Function() refresh;
  @override
  State<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends State<QueuePage> {
  late Future<QueueData> data = widget.api.board();
  Timer? timer;
  final hidden = <int>{};
  bool all = false;
  String search = '';
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          ModalRoute.of(context)!.isCurrent) {
        reload();
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void reload() {
    if (mounted) {
      setState(() {
        data = widget.api.board();
      });
    }
  }

  Future<void> execute(
    String title,
    String detail,
    Future<String?> Function(Active) act, {
    bool danger = false,
  }) async {
    if (await perform(
          context,
          title,
          detail,
          act,
          danger: danger,
          onFailure: (_) => reload(),
        ) &&
        mounted) {
      reload();
      await widget.refresh();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(tr.msgQueues),
      actions: [
        tool(
          all ? tr.msgActiveOnly : tr.msgAllPrinters,
          all ? Icons.filter_alt_off : Icons.filter_alt,
          () => setState(() => all = !all),
        ),
        tool(tr.msgRefresh, Icons.refresh, reload),
      ],
    ),
    body: FutureBuilder(
      future: data,
      builder: (context, s) {
        if (s.hasError) return problem(s.error!, reload);
        final b = s.data;
        if (b == null) return const Center(child: CircularProgressIndicator());
        final qs = b.queues.toList()
          ..sort(
            (a, b) => compareNatural(a['printer_name'], b['printer_name']),
          );
        final jobs = groupBy<Json, dynamic>(b.jobs, (j) => j['printer_id']);
        final visible = qs.where((q) {
          final items = jobs[q['printer_id']] ?? [];
          return (all ||
                  search.isNotEmpty ||
                  items.isNotEmpty ||
                  q['previous_print_failed'] == true ||
                  q['is_paused'] == true ||
                  q['auto_distribute_eligible'] == false) &&
              [
                q['printer_name'],
                ...items.map(sourceName),
              ].join(' ').toLowerCase().contains(search);
        }).toList();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: TextField(
                onChanged: (v) =>
                    setState(() => search = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: tr.msgPrinterOrFile(
                    (visible.length).toString(),
                    (qs.length).toString(),
                  ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            if (s.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(),
            if (b.missing.isNotEmpty)
              Text(
                tr.msgUnavailable((b.missing.join(", ")).toString()),
                style: const TextStyle(color: amber),
              ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 110),
                itemCount: visible.length + 1,
                itemBuilder: (_, i) {
                  final q = i == 0 ? null : visible[i - 1];
                  final list = q == null
                      ? b.auto
                      : jobs[q['printer_id']] ?? <Json>[];
                  return section(b, q, list);
                },
              ),
            ),
          ],
        );
      },
    ),
  );
  Widget section(QueueData b, Json? q, List<Json> list) {
    final id = q?['id'] as int? ?? -1, auto = q == null;
    final p = widget.rows.firstWhereOrNull((p) => p['id'] == q?['printer_id']);
    final forecast = b.forecast.firstWhereOrNull(
      (v) => v['printer_id'] == q?['printer_id'],
    );
    final time = DateTime.tryParse(forecast?['free_at'] ?? '')?.toLocal();
    final name = q?['printer_name'] ?? tr.msgAutoQueue93;
    final pending = sortedPending(list);
    void toggle(bool dist) {
      final title = dist
          ? (q!['auto_distribute_eligible'] == true
                ? tr.msgDisableAutoAssignment
                : tr.msgEnableAutoAssignment)
          : (q!['is_paused'] == true ? tr.msgResumeQueue : tr.msgPauseQueue);
      execute(
        title,
        tr.msgCurrentPrintWillContinueThisAffectsUpcoming((name).toString()),
        (a) async {
          await widget.api.toggleQueue(q, dist, a);
          return null;
        },
      );
    }

    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() {
                      if (!hidden.add(id)) hidden.remove(id);
                    }),
                    child: Row(
                      children: [
                        Icon(
                          hidden.contains(id)
                              ? Icons.chevron_right
                              : Icons.expand_more,
                          color: dim,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: auto ? mint : null,
                                ),
                              ),
                              Text(
                                [
                                  if (auto && b.missing.contains(name))
                                    tr.msgNoData
                                  else
                                    tr.msgQueued((pending.length).toString()),
                                  if (time != null &&
                                      forecast?['unknown_prints'] == 0 &&
                                      list.isNotEmpty)
                                    tr.msgDue(
                                      (time.toString().substring(
                                        11,
                                        16,
                                      )).toString(),
                                    ),
                                  if (q?['is_paused'] == true) tr.msgPause,
                                  if (q?['auto_distribute_eligible'] == false)
                                    tr.msgAutoOff,
                                ].join(' · '),
                                style: const TextStyle(
                                  color: dim,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (auto)
                  tool(
                    tr.msgRebalance,
                    Icons.balance,
                    pending.isEmpty
                        ? null
                        : () => execute(
                            tr.msgRebalance,
                            tr.msgBamDudeWillCheckJobsAndReassignCompatible(
                              (pending.length).toString(),
                            ),
                            (a) => widget.api.balance(pending, a),
                          ),
                  )
                else ...[
                  tool(
                    q['is_paused'] == true
                        ? tr.msgResumeQueue
                        : tr.msgPauseQueue480,
                    q['is_paused'] == true
                        ? Icons.play_circle
                        : Icons.pause_circle_outline,
                    () => toggle(false),
                    color: q['is_paused'] == true ? amber : mint,
                  ),
                  tool(
                    q['auto_distribute_eligible'] == true
                        ? tr.msgPauseAutoAssignment
                        : tr.msgEnableAutoAssignment,
                    q['auto_distribute_eligible'] == true
                        ? Icons.alt_route
                        : Icons.block,
                    () => toggle(true),
                    color: q['auto_distribute_eligible'] == true ? mint : amber,
                  ),
                  if (p != null)
                    tool(
                      tr.msgPrinter,
                      Icons.print_outlined,
                      () => widget.open(p),
                    ),
                ],
              ],
            ),
            if (p != null && ['RUNNING', 'PAUSE'].contains(p['state']))
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p["progress"] ?? "–"}% · ${p["subtask_name"] ?? tr.msgPrinting225}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final a in [
                    PrinterAction.pause,
                    PrinterAction.resume,
                    PrinterAction.stop,
                  ])
                    if (allowed(p, a))
                      tool(
                        a == PrinterAction.stop
                            ? tr.msgStopPrint
                            : a == PrinterAction.pause
                            ? tr.msgPausePrint
                            : tr.msgResumePrint,
                        a == PrinterAction.stop
                            ? Icons.stop_circle_outlined
                            : a == PrinterAction.pause
                            ? Icons.pause
                            : Icons.play_arrow,
                        () => execute(
                          a == PrinterAction.stop
                              ? tr.msgStopPrint484
                              : a == PrinterAction.pause
                              ? tr.msgPausePrint485
                              : tr.msgResumePrint486,
                          '$name · ${p["subtask_name"] ?? ""}',
                          (active) async {
                            await widget.api.control(p, a, active: active);
                            return null;
                          },
                          danger: a == PrinterAction.stop,
                        ),
                        color: a == PrinterAction.stop
                            ? Colors.redAccent
                            : amber,
                      ),
                ],
              ),
            if (!hidden.contains(id))
              for (final row in list)
                if (row['status'] != 'printing' ||
                    p == null ||
                    !['RUNNING', 'PAUSE'].contains(p['state']))
                  job(b, row, q),
            if (q != null &&
                ((q['failed_count'] ?? 0) + (q['cancelled_count'] ?? 0) > 0))
              TextButton.icon(
                onPressed: () => issues(q, b),
                icon: const Icon(Icons.history, size: 17),
                label: Text(
                  tr.msgFailedCancelled(
                    (q["failed_count"]).toString(),
                    (q["cancelled_count"]).toString(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> issues(Json q, QueueData b) async {
    var future = widget.api.issues(q['id']);
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => FractionallySizedBox(
        heightFactor: .76,
        child: StatefulBuilder(
          builder: (ctx, update) => FutureBuilder(
            future: future,
            builder: (ctx, s) {
              if (s.hasError) {
                return problem(
                  s.error!,
                  () => update(() => future = widget.api.issues(q['id'])),
                );
              }
              if (s.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final d = s.data!, cursor = d['next_cursor'];
              return ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  Text(
                    tr.msgHistory488((q["printer_name"]).toString()),
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  for (final row in asRows(d['items']))
                    job(b, row, q, close: () => Navigator.pop(ctx)),
                  if (cursor != null)
                    TextButton(
                      onPressed: () => update(
                        () => future = widget.api.issues(q['id'], cursor),
                      ),
                      child: Text(tr.msgNext),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget job(QueueData b, Json row, Json? q, {VoidCallback? close}) {
    final auto = q == null,
        status = row['status'],
        pending = status == 'pending';
    final order = sortedPending(
      auto
          ? b.auto
          : b.jobs.where((v) => v['printer_id'] == q['printer_id']).toList(),
    );
    final idx = order.indexWhere((v) => v['id'] == row['id']);
    Widget action(String key, String title, IconData icon) =>
        tool(title, icon, () async {
          close?.call();
          Json? target;
          if (key == 'move') {
            target = await showModalBottomSheet<Json>(
              context: context,
              builder: (c) => SafeArea(
                child: ListView(
                  children: [
                    for (final choice
                        in b.queues
                            .where((v) => v['id'] != q!['id'])
                            .sorted(
                              (a, b) => compareNatural(
                                a['printer_name'],
                                b['printer_name'],
                              ),
                            ))
                      ListTile(
                        title: Text(choice['printer_name']),
                        subtitle: Text(choice['printer_model'] ?? ''),
                        onTap: () => Navigator.pop(c, choice),
                      ),
                  ],
                ),
              ),
            );
            if (target == null || !mounted) return;
          }
          await execute(
            title,
            tr.msgCheckCompatibilityMaterialAndAnEmptyPlate(
              (q?["printer_name"] ?? tr.msgAutoQueue93).toString(),
              (target == null ? "" : " → ${target["printer_name"]}").toString(),
              (sourceName(row)).toString(),
              (row["id"]).toString(),
              (key == "assign-now"
                      ? tr.msgAssigningNowOverridesManualStartAndThe
                      : "")
                  .toString(),
            ),
            (active) async {
              await widget.api.queueAction(
                row,
                auto,
                key,
                active,
                moveTo: target,
                order: order,
              );
              return null;
            },
            danger: key == 'delete' || key == 'start',
          );
        }, color: key == 'delete' ? Colors.redAccent : dim);
    final line = detailsLine(row);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 14),
        Text(
          sourceName(row),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        Text(
          [
            '#${row["id"]}',
            if (!pending) status,
            if (line.isNotEmpty) line,
            if (row['manual_start'] == true) tr.msgManualStart,
          ].join(' · '),
          style: const TextStyle(color: dim, fontSize: 13),
        ),
        if (row['waiting_reason'] != null || row['error_message'] != null)
          Text(
            row['waiting_reason'] ?? row['error_message'],
            style: const TextStyle(color: amber),
          ),
        if (row['id'] > 0 && status != 'printing')
          Wrap(
            children: [
              if (auto && pending)
                action('assign-now', tr.msgAssignNow, Icons.flash_on),
              if (!auto && pending && row['manual_start'] == true)
                action('start', tr.msgAllowStart, Icons.play_arrow),
              if (status == 'failed' || status == 'cancelled')
                action('retry', tr.msgRetry, Icons.replay),
              if (!auto && pending)
                action('skip', tr.msgSkip493, Icons.skip_next),
              if (!auto && status == 'skipped')
                action('unskip', tr.msgRestore, Icons.undo),
              if (idx > 0) action('up', tr.msgMoveUp, Icons.arrow_upward),
              if (idx >= 0 && idx < order.length - 1)
                action('down', tr.msgMoveDown, Icons.arrow_downward),
              if (!auto && pending)
                action('move', tr.msgMove, Icons.drive_file_move_outline),
              action('clone', tr.msgDuplicate, Icons.copy),
              action('delete', tr.msgRemove, Icons.delete_outline),
            ],
          ),
      ],
    );
  }
}
