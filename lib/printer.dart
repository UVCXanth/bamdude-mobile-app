import 'language.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'actions.dart' show perform;
import 'bamdude.dart';
import 'cameras.dart' show showObjects;
import 'filament.dart';
import 'stock.dart';
import 'catalog.dart' show shortage;
import 'plate.dart';
import 'live.dart' show groupOf, remaining;
import 'main.dart' show mint, amber, dim, panel;

Map<String, String> get heaters => {
  'nozzle': tr.msgNozzle,
  'nozzle_2': tr.msgNozzle2,
  'bed': tr.msgBed,
  'chamber': tr.msgChamber,
};
String job(Json p) =>
    p['subtask_name'] ?? p['current_print'] ?? p['gcode_file'] ?? '';
String hmsCode(Json error) {
  final attr = error['attr'] as int? ?? 0;
  final code =
      int.tryParse(
        error['code'].toString().replaceFirst('0x', ''),
        radix: 16,
      ) ??
      0;
  String hex(int v) =>
      (v & 65535).toRadixString(16).padLeft(4, '0').toUpperCase();
  return hex((attr >> 16) & 65535 != 0 ? attr >> 16 : attr) + hex(code);
}

class PrinterPage extends StatefulWidget {
  const PrinterPage({
    super.key,
    required this.initial,
    required this.printer,
    required this.api,
    required this.refresh,
  });
  final Json initial;
  final ValueNotifier<Json?> printer;
  final BamDude api;
  final Future<void> Function() refresh;
  @override
  State<PrinterPage> createState() => _PrinterPageState();
}

class _PrinterPageState extends State<PrinterPage> {
  int get id => widget.initial['id'];
  bool busy = false, reading = false, camera = false;
  int epoch = 0;
  String? notice, queueError;
  Timer? timer;
  List<Json>? queue;
  SlotAssignments slots = {}, offers = {};
  int slotRead = 0;
  String? slotError;
  Json? descriptions;
  Json? previous;
  late Future<Uint8List> cover;
  @override
  void initState() {
    super.initState();
    widget.printer.addListener(changed);
    changed();
  }

  @override
  void dispose() {
    widget.printer.removeListener(changed);
    timer?.cancel();
    super.dispose();
  }

  void changed() {
    final p = widget.printer.value;
    if (p == null) {
      epoch++;
      camera = false;
      slots = {};
      offers = {};
      slotError = null;
      timer?.cancel();
    } else {
      if (p['connected'] != true) camera = false;
      if (previous == null ||
          previous?['connected'] != p['connected'] ||
          job(p) != job(previous!) ||
          previous?['cover_url'] != p['cover_url'] ||
          previous?['current_archive_id'] != p['current_archive_id']) {
        if (p['cover_url'] != null && p['connected'] == true) {
          cover = widget.api
              .picture(id, p['connector_identity'], camera: false)
              .catchError((_) => Uint8List(0));
        }
      }
      if (previous == null ||
          previous?['state'] != p['state'] ||
          (descriptions == null &&
              (p['hms_errors'] as List?)?.isNotEmpty == true)) {
        unawaited(read());
      }
    }
    if (p == null ||
        previous == null ||
        !sameJob(p, previous!) ||
        p['connected'] != true) {
      offers = {};
    }
    previous = p;
    setState(() {});
  }

  Future<void> readSlots(int run) async {
    final serial = ++slotRead;
    final printer = widget.printer.value;
    try {
      final result = await widget.api.assignments(id);
      if (!mounted || run != epoch || serial != slotRead) return;
      setState(() {
        slots = result;
        offers = {};
        slotError = null;
      });
      if (printer == null ||
          printer['connected'] != true ||
          printer['connector_identity'] == null ||
          result.values.any((e) => e['spoolman_spool_id'] != null)) {
        return;
      }
      try {
        final next = await widget.api.fullSpoolOffers(id);
        final latest = widget.printer.value;
        if (!mounted ||
            run != epoch ||
            serial != slotRead ||
            latest == null ||
            !sameJob(printer, latest)) {
          return;
        }
        setState(() => offers = next);
      } catch (_) {
        // Optional capability. Older servers still support manual assignments.
      }
    } catch (e) {
      if (!mounted || run != epoch || serial != slotRead) return;
      setState(() {
        offers = {};
        slots = {};
        slotError = e is FarmError && e.status == 403
            ? tr.msgNoAccessToSpoolAssignments
            : tr.msgInventoryUnavailableShowingPrinterData;
      });
    }
  }

  Future<void> read() async {
    if (reading || !mounted || widget.printer.value == null) return;
    reading = true;
    timer?.cancel();
    final run = epoch;
    final inventory = readSlots(run);
    try {
      final list = await widget.api.queue(id);
      if (!mounted || run != epoch) return;
      queue = list;
      queueError = null;
    } catch (e) {
      if (!mounted || run != epoch) return;
      queueError = explain(e);
    } finally {
      if (mounted && run == epoch) setState(() {});
      await inventory;
      reading = false;
      if (mounted && widget.printer.value != null) {
        setState(() {});
        timer = Timer(Duration(seconds: run == epoch ? 30 : 0), read);
      }
    }
    if (descriptions == null &&
        (widget.printer.value?['hms_errors'] as List?)?.isNotEmpty == true) {
      try {
        final data = await widget.api.hms(id);
        if (mounted && run == epoch) setState(() => descriptions = data);
      } catch (_) {
        /* A code remains usable when no catalogue is available. */
      }
    }
  }

  Widget quickChange(Json p, int unit, int slot) {
    final offer = offers[(unit, slot)];
    if (offer == null ||
        offer['previous_spool_id'] != slots[(unit, slot)]?['spool_id']) {
      return const SizedBox.shrink();
    }
    final group = offer['group'] as Json;
    final title = [
      group['brand'],
      group['material'],
      group['subtype'],
      tr.msgG(group['label_weight'].toString()),
    ].whereType<String>().where((v) => v.trim().isNotEmpty).join(' · ');
    if (offer['preview_token'] == null || offer['spool_id'] is! int) {
      return Text(tr.noFullSpools, style: const TextStyle(color: amber));
    }
    final rgba = group['rgba']?.toString() ?? '';
    final color = rgba.length == 8
        ? int.tryParse(rgba.substring(0, 6), radix: 16)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: OutlinedButton.icon(
        onPressed: busy
            ? null
            : () async {
                final run = epoch;
                setState(() => busy = true);
                try {
                  await perform(
                    context,
                    tr.newFullSpool,
                    "${p['name']} · ${slotName(unit, slot)}\n$title · #${offer['spool_id']}\n#$rgba\n\n${tr.confirmFullSpool}",
                    (active) => widget.api.confirmFullSpool(
                      p,
                      offer,
                      () =>
                          active() &&
                          run == epoch &&
                          widget.printer.value != null &&
                          sameJob(p, widget.printer.value!) &&
                          widget.printer.value!['connected'] == true,
                    ),
                  );
                } finally {
                  if (mounted) {
                    setState(() {
                      busy = false;
                      offers = {};
                    });
                    if (run == epoch) unawaited(readSlots(run));
                  }
                }
              },
        icon: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: dim, width: 2),
            color: color == null ? dim : Color(0xff000000 | color),
          ),
        ),
        label: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr.newFullSpool,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> refresh() async {
    await widget.refresh();
    if (mounted) await read();
  }

  Future<void> act(Json p, PrinterAction a, {String? heater}) async {
    if (busy || widget.printer.value == null) return;
    final run = epoch;
    bool active() =>
        mounted &&
        run == epoch &&
        widget.printer.value != null &&
        sameJob(p, widget.printer.value!) &&
        widget.printer.value!['connected'] == true;
    setState(() {
      busy = true;
      notice = null;
    });
    WaitingPrint? held;
    int? target;
    final title = switch (a) {
      PrinterAction.pause => tr.msgPause438,
      PrinterAction.resume => tr.msgResume,
      PrinterAction.stop => tr.msgStopPrint,
      PrinterAction.repeat => tr.msgReprint,
      PrinterAction.light =>
        p['chamber_light'] == true ? tr.msgLightOff : tr.msgLightOn,
      PrinterAction.heat => tr.msgSetTemperature,
    };
    try {
      if (a == PrinterAction.repeat) {
        held = await widget.api.waiting(id);
        if (!held.repeatable) {
          throw FarmError(tr.msgCheckTheOrderOrCalibrationInBamDude);
        }
      }
      if (!active() || !mounted) return;
      final range = limits(p, heater);
      bool checked = false;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) {
            final valid =
                allowed(p, a, heater: heater, target: target) &&
                (held == null || checked);
            return AlertDialog(
              scrollable: true,
              title: Text('$title?'),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p['name'],
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: mint,
                    ),
                  ),
                  if (held != null || job(p).isNotEmpty)
                    Text(held?.name ?? job(p)),
                  if (a == PrinterAction.stop)
                    Text(
                      tr.msgThisCancelsTheCurrentJobYouCannot,
                      style: TextStyle(color: amber),
                    ),
                  if (held != null) ...[
                    if (held.orderCode != null)
                      Text(tr.msgOrder447((held.orderCode).toString())),
                    Text(tr.msgTheJobWillMoveToTheFront),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: checked,
                      onChanged: (v) => update(() => checked = v == true),
                      title: Text(tr.msgAllPartsRemovedPlateCleanAndReady),
                    ),
                  ],
                  if (range != null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          update(() => target = int.tryParse(v.trim())),
                      decoration: InputDecoration(
                        labelText: '${heaters[heater]} · °C',
                        helperText: tr.msgC0TurnsOffHeating(
                          (range.$1).toString(),
                          (range.$2).toString(),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(tr.msgBack),
                ),
                FilledButton(
                  style: a == PrinterAction.stop
                      ? FilledButton.styleFrom(
                          backgroundColor: Colors.red.shade300,
                        )
                      : null,
                  onPressed: valid ? () => Navigator.pop(ctx, true) : null,
                  child: Text(
                    a == PrinterAction.heat && valid ? '$target °C' : title,
                  ),
                ),
              ],
            );
          },
        ),
      );
      if (accepted != true || !mounted) return;
      await widget.api.control(
        p,
        a,
        active: active,
        held: held,
        heater: heater,
        target: target,
      );
      if (!mounted) return;
      notice = tr.msgCommandSentCheckPrinterStatus;
      await refresh();
    } catch (e) {
      notice = explain(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget box(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: panel,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: dim,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = widget.printer.value;
    final name = widget.initial['name'];
    if (p == null) {
      return Scaffold(
        appBar: AppBar(title: Text(name)),
        body: Center(
          child: TextButton.icon(
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
            label: Text(tr.msgRefreshPrinterStatus),
          ),
        ),
      );
    }
    final g = groupOf(p);
    final online = p['connected'] == true;
    Future<void> pick(int unit, int slot) async {
      final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              StockPage(widget.api, printer: p, unit: unit, slot: slot),
        ),
      );
      if (result == true && mounted) await refresh();
    }

    final progress = (p['progress'] as num?)?.clamp(0, 100);
    final minutes = p['remaining_time'];
    final running = online && ['RUNNING', 'PAUSE'].contains(p['state']);
    final errors = (p['hms_errors'] as List?) ?? [];
    final temps = p['temperatures'] ?? {};
    final units = (p['ams'] as List?) ?? [];
    final ext = (p['vt_tray'] as List?) ?? [];
    final status = !online
        ? tr.msgOffline
        : switch (p['state']) {
            'FAILED' => tr.msgFailed,
            'PAUSE' => tr.msgPause,
            'RUNNING' => tr.msgPrinting111,
            _ => g.title,
          };
    Widget button(PrinterAction a, String label, IconData icon) =>
        FilledButton.tonalIcon(
          onPressed: busy ? null : () => act(p, a),
          icon: Icon(
            icon,
            size: 20,
            color: a == PrinterAction.stop ? Colors.red.shade300 : null,
          ),
          label: Text(label),
        );
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(name),
          actions: [
            IconButton(
              tooltip: tr.msgRefresh,
              onPressed: busy ? null : refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: RefreshIndicator(
                onRefresh: refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(14),
                  children: [
                    if (busy)
                      Text(tr.msgCheckingStatus, style: TextStyle(color: mint)),
                    if (notice != null)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          notice!,
                          style: const TextStyle(color: amber),
                        ),
                        trailing: IconButton(
                          onPressed: () => setState(() => notice = null),
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    box(
                      [
                        status,
                        if (p['effective_model'] != null) p['effective_model'],
                      ].join('  ·  '),
                      [
                        if (online &&
                            job(p).isNotEmpty &&
                            (running || canReview(p)))
                          Row(
                            children: [
                              if (p['cover_url'] != null)
                                FutureBuilder<Uint8List>(
                                  future: cover,
                                  builder: (_, s) => s.data?.isNotEmpty == true
                                      ? Padding(
                                          padding: const EdgeInsets.only(
                                            right: 12,
                                          ),
                                          child: Image.memory(
                                            s.data!,
                                            width: 68,
                                            height: 68,
                                            cacheWidth: 192,
                                            errorBuilder: (_, _, _) =>
                                                const SizedBox.shrink(),
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              Expanded(
                                child: Text(
                                  job(p),
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        if (running && progress != null) ...[
                          const SizedBox(height: 14),
                          LinearProgressIndicator(
                            value: progress / 100,
                            minHeight: 7,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 14,
                            children: [
                              Text(
                                '${progress.round()}%',
                                style: const TextStyle(color: mint),
                              ),
                              if (minutes is num && minutes > 0)
                                Text(remaining(minutes)),
                              if (p['layer_num'] != null &&
                                  p['total_layers'] != null)
                                Text(
                                  tr.msgLayer(
                                    (p["layer_num"]).toString(),
                                    (p["total_layers"]).toString(),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (canReview(p) || running) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              if (canReview(p))
                                FilledButton(
                                  onPressed: busy
                                      ? null
                                      : () => Navigator.pop(context, true),
                                  child: Text(tr.msgCollectPrint275),
                                ),
                              if (allowed(p, PrinterAction.repeat))
                                button(
                                  PrinterAction.repeat,
                                  tr.msgRetry,
                                  Icons.replay,
                                ),
                              if (allowed(p, PrinterAction.pause))
                                button(
                                  PrinterAction.pause,
                                  tr.msgPause,
                                  Icons.pause,
                                ),
                              if (allowed(p, PrinterAction.resume))
                                button(
                                  PrinterAction.resume,
                                  tr.msgResume,
                                  Icons.play_arrow,
                                ),
                              if (allowed(p, PrinterAction.stop))
                                button(
                                  PrinterAction.stop,
                                  tr.msgStop,
                                  Icons.stop,
                                ),
                            ],
                          ),
                        ],
                        if (online) ...[
                          const Divider(height: 24),
                          Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () =>
                                    setState(() => camera = !camera),
                                icon: Icon(
                                  camera
                                      ? Icons.videocam_off_outlined
                                      : Icons.videocam_outlined,
                                ),
                                label: Text(
                                  camera ? tr.msgClose : tr.msgChamber,
                                ),
                              ),
                              if (running)
                                OutlinedButton.icon(
                                  onPressed: busy
                                      ? null
                                      : () => showObjects(
                                          context,
                                          widget.api,
                                          p,
                                          () {
                                            if (!mounted || busy) return false;
                                            final latest = widget.printer.value;
                                            return latest != null &&
                                                latest['connected'] == true &&
                                                sameJob(p, latest);
                                          },
                                        ),
                                  icon: const Icon(Icons.layers_clear_outlined),
                                  label: Text(tr.msgSkipObject457),
                                ),
                              if (allowed(p, PrinterAction.light))
                                button(
                                  PrinterAction.light,
                                  tr.msgLight,
                                  p['chamber_light'] == true
                                      ? Icons.lightbulb
                                      : Icons.lightbulb_outline,
                                ),
                            ],
                          ),
                          if (camera)
                            CameraFrames(
                              key: ValueKey(p['connector_identity']),
                              api: widget.api,
                              id: id,
                              identity: p['connector_identity'],
                            ),
                        ],
                      ],
                    ),
                    if (online && errors.isNotEmpty)
                      box(tr.msgHMSAlert, [
                        for (final e in errors)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Text(
                              '${e["full_code"] == null || e["full_code"] == "" ? hmsCode(e) : e["full_code"]}  ·  ${descriptions?[e["full_code"]] ?? descriptions?[hmsCode(e)] ?? tr.msgCheckTheMessageOnThePrinter}',
                              style: const TextStyle(color: amber),
                            ),
                          ),
                      ]),
                    if (online && temps.isNotEmpty)
                      box(tr.msgTemperature, [
                        for (final key in heaters.keys)
                          if (temps[key] is num)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              title: Text(heaters[key]!),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${temps[key].round()}°${temps["${key}_target"] is num ? " / ${temps["${key}_target"].round()}°" : ""}',
                                    style: const TextStyle(fontSize: 17),
                                  ),
                                  if (allowed(
                                    p,
                                    PrinterAction.heat,
                                    heater: key,
                                    target: 0,
                                  ))
                                    const Icon(
                                      Icons.edit_outlined,
                                      size: 19,
                                      color: mint,
                                    ),
                                ],
                              ),
                              onTap:
                                  busy ||
                                      !allowed(
                                        p,
                                        PrinterAction.heat,
                                        heater: key,
                                        target: 0,
                                      )
                                  ? null
                                  : () =>
                                        act(p, PrinterAction.heat, heater: key),
                            ),
                      ]),
                    box(
                      tr.msgQueue(
                        (queueError != null ? "—" : queue?.length ?? "…")
                            .toString(),
                      ),
                      [
                        if (queue?.firstOrNull case final Json next)
                          if (next['use_ams'] == false)
                            if (shortage(next['filament_used_grams'], [
                                  for (final e in slots.entries)
                                    if (e.key.$1 == 255) e.value,
                                ])
                                case final String alert)
                              Text(alert, style: const TextStyle(color: amber)),
                        if (queueError != null)
                          Text(
                            queueError!,
                            style: const TextStyle(color: amber),
                          )
                        else if (queue == null)
                          Text(tr.msgRefreshing)
                        else if (queue!.isEmpty)
                          Text(tr.msgNoPendingJobs)
                        else
                          for (final pair in queue!.indexed)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Text(
                                '${pair.$1 + 1}',
                                style: const TextStyle(
                                  color: mint,
                                  fontSize: 18,
                                ),
                              ),
                              title: Text(
                                pair.$2['archive_name'] ??
                                    pair.$2['library_file_name'] ??
                                    tr.msgJob((pair.$2["id"]).toString()),
                              ),
                              subtitle: Text(
                                [
                                  if (pair.$2['print_time_seconds'] is num)
                                    remaining(
                                      pair.$2['print_time_seconds'] / 60,
                                    ),
                                  if (pair.$2['waiting_reason'] != null)
                                    pair.$2['waiting_reason'],
                                ].join('  ·  '),
                              ),
                            ),
                      ],
                    ),
                    if (online && slotError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          slotError!,
                          style: const TextStyle(color: amber),
                        ),
                      ),
                    if (online)
                      for (final u in units)
                        box(
                          'AMS ${u["id"] + 1}${u["humidity"] == null ? "" : "  ·  ${u["humidity"]}%"}',
                          [
                            for (final t in u['tray'] ?? u['trays'] ?? []) ...[
                              FilamentSlot(
                                tray: t,
                                assignment:
                                    slots[(u['id'] as int, t['id'] as int)],
                                label: '${t["id"] + 1}',
                              ),
                              quickChange(p, u['id'], t['id']),
                              if (slotWritable(p))
                                TextButton.icon(
                                  onPressed: () => pick(u['id'], t['id']),
                                  icon: const Icon(Icons.link),
                                  label: Text(
                                    tr.msgSlotInventory(
                                      (t["id"] + 1).toString(),
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                    if (online)
                      box(
                        tr.msgExternalSpool,
                        externalSlots(
                          ext,
                          slots,
                          quickChange: (i) => quickChange(p, 255, i),
                          onPick: slotWritable(p) ? (i) => pick(255, i) : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CameraFrames extends StatefulWidget {
  const CameraFrames({
    super.key,
    required this.api,
    required this.id,
    required this.identity,
    this.wallIndex,
  });
  final BamDude api;
  final int id;
  final String? identity;
  final int? wallIndex;
  @override
  State<CameraFrames> createState() => _CameraFramesState();
}

class _CameraFramesState extends State<CameraFrames>
    with WidgetsBindingObserver {
  Timer? timer;
  Uint8List? frame;
  String? error;
  bool current = false, foreground = false, loading = false;
  int generation = 0;
  bool get active => mounted && current && foreground;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    foreground =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.isCurrentOf(context) ?? true;
    if (current == visible) return;
    current = visible;
    sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    setState(sync);
  }

  void sync() {
    generation++;
    timer?.cancel();
    frame = null;
    error = null;
    if (!active || loading) return;
    if ((widget.wallIndex ?? 0) == 0) {
      next();
    } else {
      timer = Timer(Duration(milliseconds: 250 * widget.wallIndex!), next);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  Future<void> next() async {
    if (!active || loading) return;
    loading = true;
    final token = generation;
    try {
      final data = await widget.api.picture(
        widget.id,
        widget.identity,
        camera: true,
      );
      if (!active || token != generation) return;
      setState(() {
        frame = data;
        error = null;
      });
      timer = Timer(
        Duration(milliseconds: widget.wallIndex == null ? 1200 : 6000),
        next,
      );
    } catch (e) {
      if (active && token == generation) {
        setState(() {
          error = explain(e);
          frame = null;
        });
        if (widget.wallIndex != null) {
          timer = Timer(const Duration(seconds: 30), next);
        }
      }
    } finally {
      loading = false;
      if (active && token != generation) timer = Timer(Duration.zero, next);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: widget.wallIndex == null ? 10 : 0),
    child: error != null
        ? Center(
            child: Text(
              widget.wallIndex == null ? error! : tr.msgFrameUnavailable465,
              style: const TextStyle(color: amber),
            ),
          )
        : frame == null
        ? Center(child: Text(tr.msgLoadingFrame))
        : ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              frame!,
              cacheWidth: widget.wallIndex == null ? 960 : 560,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Text(tr.msgFrameUnavailable465),
            ),
          ),
  );
}
