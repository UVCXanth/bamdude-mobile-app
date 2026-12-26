import 'language.dart';

import 'package:material_ui/material_ui.dart';
import 'package:collection/collection.dart';

import 'bamdude.dart';
import 'main.dart' show dim, mint, panel, amber;

String hour(DateTime t) => t.toLocal().toString().substring(11, 16);
List<Json> finishing(List<Json> rows) =>
    rows
        .where(
          (p) =>
              p['connected'] == true &&
              p['state'] == 'RUNNING' &&
              p['remaining_time'] is num &&
              p['remaining_time'] > 0,
        )
        .toList()
      ..sort(
        (a, b) => (a['remaining_time'] as num).compareTo(b['remaining_time']),
      );

Map<String, String> get reasons => {
  'filament_runout': tr.msgOutOfFilament,
  'plate_clear': tr.msgCollectPrint,
  'plate_changer_empty': tr.msgAddPlates,
  'no_card_no_internal': tr.msgNoSDCard,
  'card_unusable': tr.msgCheckSDCard,
  'load_filament': tr.msgCheckFilament,
  'start_staged': tr.msgManualStartRequired,
  'sensor_interlock': tr.msgSensorInterlock,
  'power_on_failed': tr.msgCouldNotPowerOnPrinter,
};

typedef Supply = ({num? left, num? need, int? fits, String? reason});
Supply supply(Json p, List<Json> jobs, Inventory? inv) {
  // Count assigned jobs only. A running plate may already have used some filament.
  // Do not double charge its entire estimate or interpolate consumption from progress.
  final pending =
      jobs
          .where((j) => j['printer_id'] == p['id'] && j['status'] == 'pending')
          .toList()
        ..sortBy<num>((j) => j['position'] ?? 0);
  final weights = pending
      .map((j) => j['filament_used_grams'])
      .whereType<num>()
      .where((v) => v > 0);
  final requiredGrams = weights.length == pending.length ? weights.sum : null;
  Supply unknown(String why, [num? left]) =>
      (left: left, need: requiredGrams, fits: null, reason: why);
  if (inv == null) return unknown(tr.msgInventoryUnavailable);
  final links = inv.links.where((s) => s['printer_id'] == p['id']).toList();
  if (links.length != 1 ||
      links.single['ams_id'] != 255 ||
      links.single['pending_config'] == true ||
      (p['ams'] is List && (p['ams'] as List).isNotEmpty) ||
      (p['vt_tray'] is List && (p['vt_tray'] as List).length > 1)) {
    return unknown(tr.msgOneExternalSpoolRequired);
  }
  final key = inv.remote ? 'spoolman_spool_id' : 'spool_id';
  final id = links.single[key];
  if (id == null || inv.links.where((l) => l[key] == id).length != 1) {
    return unknown(tr.msgCheckSpoolAssignment);
  }
  final spool = inv.spools.firstWhereOrNull((s) => s['id'] == id);
  final total = spool?['label_weight'], used = spool?['weight_used'];
  if (total is! num || total <= 0 || used is! num || used < 0) {
    return unknown(tr.msgUnknownWeight);
  }
  final left = (total - used).clamp(0, total);
  if (requiredGrams == null) return unknown(tr.msgMissingJobWeights, left);
  if (pending.any((j) => ((j['filaments'] as List?)?.length ?? 0) > 1)) {
    return unknown(tr.msgMultipleMaterials, left);
  }
  if (p['connected'] != true ||
      ['RUNNING', 'PAUSE', 'PREPARE'].contains(p['state'])) {
    return unknown(tr.msgExcludesRemainingWorkOnTheCurrentPrint, left);
  }
  var count = 0;
  num available = left;
  for (final weight in weights) {
    if (weight > available) break;
    count++;
    available -= weight;
  }
  return (left: left, need: requiredGrams, fits: count, reason: null);
}

String supplyLine(Supply s) {
  String amount(num? g) => g == null ? '?' : tr.msgG((g.ceil()).toString());
  final delta = s.left != null && s.need != null ? s.need! - s.left! : null;
  return [
    tr.msgLeftQueued((amount(s.left)).toString(), (amount(s.need)).toString()),
    if (s.reason != null) s.reason!,
    if (delta != null && delta > 0)
      tr.msgShortByAtLeast((amount(delta)).toString()),
    if (s.fits != null) tr.msgEnoughFilamentForJobs((s.fits).toString()),
  ].join('\n');
}

class ShiftCard extends StatelessWidget {
  const ShiftCard({
    super.key,
    required this.rows,
    required this.ready,
    required this.onWalk,
    required this.onOpen,
    required this.sort,
    required this.stamp,
  });
  final List<Json> rows;
  final int ready;
  final VoidCallback? onWalk;
  final ValueChanged<int> onOpen;
  final VoidCallback sort;
  final DateTime stamp;
  @override
  Widget build(BuildContext context) {
    final soon = finishing(rows);
    final in30 = soon.where((p) => p['remaining_time'] <= 30).length;
    final next = soon.firstOrNull;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xff183c39), Color(0xff202833)],
        ),
        border: Border.all(color: const Color(0xff32534e)),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => onOpen(1),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        next == null
                            ? tr.msgNoEstimatedFinishTimes
                            : tr.msgNextToFinish((next['name']).toString()),
                        style: const TextStyle(
                          color: mint,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (next != null)
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          children: [
                            Text(
                              '≈ ${hour(stamp.add(Duration(minutes: (next["remaining_time"] as num).ceil())))}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 27,
                              ),
                            ),
                            Text(
                              tr.msgWithin30Min((in30).toString()),
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                onPressed: sort,
                tooltip: tr.msgRoundOrder,
                icon: const Icon(Icons.route_outlined, color: mint),
              ),
            ],
          ),
          if (ready > 0) ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: onWalk,
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(tr.msgStartRound((ready).toString())),
            ),
          ],
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.spaceBetween,
            children: [
              for (final (i, icon, label) in [
                (0, Icons.checklist_rounded, tr.msgTasks),
                (1, Icons.schedule, tr.msgPlan),
                (2, Icons.album_outlined, tr.msgFilament),
              ])
                TextButton.icon(
                  onPressed: () => onOpen(i),
                  icon: Icon(icon, size: 18),
                  label: Text(label),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    minimumSize: const Size(60, 44),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class BriefPage extends StatefulWidget {
  const BriefPage(
    this.api,
    this.rows,
    this.section,
    this.open,
    this.queue, {
    super.key,
  });
  final BamDude api;
  final List<Json> rows;
  final int section;
  final ValueChanged<Json> open;
  final VoidCallback queue;
  @override
  State<BriefPage> createState() => _BriefPageState();
}

class _BriefPageState extends State<BriefPage> {
  late int section = widget.section;
  List<Json> rows = [];
  List<Json> jobs = [], groups = [], queues = [], bars = [];
  final missing = <String>[];
  DateTime? stamp;
  bool busy = false, limited = false;
  Inventory? inventory;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      missing.clear();
    });
    rows = widget.rows;
    groups = [];
    jobs = [];
    queues = [];
    bars = [];
    inventory = null;
    limited = false;
    Future<void> fetch(String name, Future<void> Function() call) async {
      try {
        await call();
      } catch (_) {
        missing.add(name);
      }
    }

    await Future.wait([
      fetch(tr.msgStatus, () async {
        rows = await widget.api.statuses(
          widget.rows.map((r) => r['id'] as int).toList(),
        );
      }),
      if (section == 0) ...[
        fetch(tr.msgTasks, () async {
          groups = asRows((await widget.api.readPath('queue/todo'))['groups']);
        }),
        fetch(tr.msgQueues, () async {
          queues = await widget.api.queues();
        }),
      ],
      if (section == 1)
        fetch(tr.msgPlan, () async {
          final r = await widget.api.readPath('queue/timeline?hours=12');
          bars = asRows(r['bars']);
          limited =
              r['too_large'] == true ||
              (r['undrawn'] as List? ?? []).isNotEmpty;
        }),
      if (section == 2) ...[
        fetch(tr.msgJobs, () async {
          jobs = await widget.api.pendingJobs();
        }),
        fetch(tr.msgInventory, () async {
          inventory = await widget.api.inventory();
        }),
      ],
    ]);
    if (mounted) {
      setState(() {
        busy = false;
        stamp = DateTime.now();
      });
    }
  }

  Widget item(
    int? id,
    String name,
    String title,
    String hint,
    IconData icon, [
    Color color = mint,
  ]) {
    final p = rows.firstWhereOrNull((e) => e['id'] == id);
    return Card(
      color: panel,
      child: ListTile(
        onTap: () {
          Navigator.pop(context);
          if (p != null) {
            widget.open(p);
          } else {
            widget.queue();
          }
        },
        leading: Icon(icon, color: color),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([title, hint].where((t) => t.isNotEmpty).join('\n')),
        trailing: const Icon(Icons.chevron_right, size: 19, color: dim),
      ),
    );
  }

  List<Widget> tasks() {
    final result = <Widget>[];
    final included = <int>{};
    for (final group in groups) {
      final id = group['printer_id'] as int?;
      if (id != null) included.add(id);
      for (final e in asRows(group['entries'])) {
        final hints = [
          if (e['detail'] != null) e['detail'],
          for (final f in asRows(e['filaments'] ?? []))
            [
              f['type'],
              f['color_name'],
              if (f['no_stock'] == true) tr.msgOutOfStock,
              if (f['required_grams'] != null)
                tr.msgG((f['required_grams']).toString()),
            ].where((v) => v != null && v != '').join(' · '),
          for (final j in asRows(e['jobs'] ?? []).take(2)) j['name'],
        ];
        result.add(
          item(
            id,
            id == null
                ? tr.msgAutoQueue(
                    (group['target_model'] ?? group['printer_name']).toString(),
                  )
                : group['printer_name'],
            reasons[e['kind']] ?? tr.msgCheckPrinter,
            hints.join('\n'),
            Icons.task_alt,
            amber,
          ),
        );
      }
    }
    for (final p in rows) {
      final disconnected = p['connected'] != true;
      final reason = disconnected
          ? tr.msgDisconnected
          : p['state'] == 'FAILED' || p['state'] == 'ERROR'
          ? tr.msgPrintFailed
          : (p['hms_errors'] as List? ?? []).isNotEmpty
          ? tr.msgHMSError
          : !included.contains(p['id'])
          ? canReview(p)
                ? tr.msgCollectPrint
                : p['state'] == 'PAUSE'
                ? tr.msgPause
                : null
          : null;
      if (reason != null) {
        result.add(
          item(
            p['id'],
            p['name'],
            reason,
            '',
            Icons.info_outline,
            disconnected ? dim : amber,
          ),
        );
      }
    }
    for (final q in queues.where((q) => q['is_paused'] == true)) {
      result.add(
        item(
          null,
          q['printer_name'],
          tr.msgQueuePaused,
          tr.msgOpenQueues,
          Icons.pause_circle_outline,
          amber,
        ),
      );
    }
    return result;
  }

  List<Widget> plan() {
    final next = finishing(rows);
    final future =
        bars.where((b) => b['running'] != true && b['finish'] != null).toList()
          ..sortBy<String>((b) => b['finish']);
    return [
      Text(
        tr.msgWithin30MinWithin1Hour(
          (next.where((p) => p["remaining_time"] <= 30).length).toString(),
          (next.where((p) => p["remaining_time"] <= 60).length).toString(),
        ),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      for (final p in next)
        item(
          p['id'],
          p['name'],
          tr.msgMin88(
            (hour(
              stamp!.add(
                Duration(minutes: (p['remaining_time'] as num).ceil()),
              ),
            )).toString(),
            (p['remaining_time']).toString(),
          ),
          p['subtask_name'] ?? '',
          Icons.timer_outlined,
        ),
      const SizedBox(height: 14),
      Text(
        tr.msgNext12Hours,
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
      ),
      Text(
        tr.msgAssumesImmediateCollectionAndStart(
          (limited ? tr.msgSomeJobsHaveNoEstimate : "").toString(),
        ),
        style: const TextStyle(color: dim),
      ),
      if (future.isEmpty) Text(tr.msgNoPlannedCompletionsInView),
      for (final b in future)
        item(
          b['printer_id'],
          rows.firstWhereOrNull((p) => p['id'] == b['printer_id'])?['name'] ??
              tr.msgPrinter,
          '≈ ${hour(DateTime.parse(b['print_start']))} — ${hour(DateTime.parse(b['finish']))}',
          b['auto_item_id'] != null ? tr.msgAutoQueue93 : tr.msgFromQueue,
          Icons.schedule,
          dim,
        ),
    ];
  }

  List<Widget> plastic() {
    final results = <({Json p, Supply s})>[
      for (final p in rows)
        if (jobs.any(
          (j) => j['printer_id'] == p['id'] && j['status'] == 'pending',
        ))
          (p: p, s: supply(p, jobs, inventory)),
    ];
    bool low(Supply s) => s.need != null && s.left != null && s.need! > s.left!;
    results.sortBy<num>(
      (r) => low(r.s)
          ? 0
          : r.s.reason != null
          ? 1
          : 2,
    );
    return [
      Text(
        tr.msgBeforeTheNextShift,
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
      ),
      Text(
        tr.msgBasedOnAssignedJobWeightsExcludesThe,
        style: TextStyle(color: dim),
      ),
      if (results.isEmpty) Text(tr.msgNoVisibleQueuedJobs),
      for (final r in results)
        item(
          r.p['id'],
          r.p['name'],
          supplyLine(r.s),
          '',
          Icons.album_outlined,
          low(r.s)
              ? amber
              : r.s.reason != null
              ? dim
              : mint,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final children = busy
        ? <Widget>[]
        : switch (section) {
            0 => tasks(),
            1 => plan(),
            _ => plastic(),
          };
    return Scaffold(
      appBar: AppBar(
        title: Text(tr.msgShift),
        actions: [
          IconButton(
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: 0, label: Text(tr.msgTasks)),
                      ButtonSegment(value: 1, label: Text(tr.msgPlan)),
                      ButtonSegment(value: 2, label: Text(tr.msgFilament)),
                    ],
                    selected: {section},
                    onSelectionChanged: busy
                        ? null
                        : (s) {
                            section = s.first;
                            load();
                          },
                  ),
                ),
                if (busy)
                  const LinearProgressIndicator()
                else
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                        children: [
                          Text(
                            tr.msgSnapshotAtPullToRefresh(
                              (hour(stamp!)).toString(),
                            ),
                            style: const TextStyle(color: dim),
                          ),
                          if (missing.isNotEmpty)
                            Text(
                              tr.msgPartialData(
                                (missing.join(", ")).toString(),
                              ),
                              style: const TextStyle(color: amber),
                            ),
                          const SizedBox(height: 14),
                          if (children.isEmpty && missing.isEmpty)
                            Text(tr.msgNoOperatorTasks),
                          ...children,
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
