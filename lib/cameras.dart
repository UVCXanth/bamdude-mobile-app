import 'language.dart';

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'bamdude.dart';
import 'main.dart' show mint, amber, dim, panel;
import 'printer.dart' show CameraFrames, job;

bool _printing(Json p) =>
    p['connected'] == true && const ['RUNNING', 'PAUSE'].contains(p['state']);

class CameraWall extends StatefulWidget {
  const CameraWall({
    super.key,
    required this.api,
    required this.rows,
    required this.fresh,
    required this.openPrinter,
  });
  final BamDude api;
  final List<Json> rows;
  final ValueListenable<bool> fresh;
  final void Function(Json) openPrinter;
  @override
  State<CameraWall> createState() => _CameraWallState();
}

class _CameraWallState extends State<CameraWall> {
  bool running = false, paused = false;
  int page = 0;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.fresh,
    builder: (context, fresh, _) => LayoutBuilder(
      builder: (context, box) {
        final rows = running
            ? widget.rows.where(_printing).toList()
            : widget.rows;
        final columns = box.maxWidth >= 1024
            ? 3
            : box.maxWidth >= 580
            ? 2
            : 1;
        final count = columns * (box.maxHeight < 490 ? 1 : 2);
        final pages = math.max(1, (rows.length / count).ceil());
        final current = math.min(page, pages - 1);
        final visible = rows.skip(current * count).take(count);
        final width = (box.maxWidth - 24 - (columns - 1) * 10) / columns;
        void step(int delta) =>
            setState(() => page = (current + delta).clamp(0, pages - 1));
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilterChip(
                        label: Text(tr.msgPrinting),
                        selected: running,
                        onSelected: (v) => setState(() {
                          running = v;
                          page = 0;
                        }),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: paused ? tr.msgResumeUpdates : tr.msgPauseUpdates,
                    onPressed: () => setState(() => paused = !paused),
                    icon: Icon(
                      paused
                          ? Icons.play_circle_outline
                          : Icons.pause_circle_outline,
                    ),
                  ),
                  IconButton(
                    tooltip: tr.msgPreviousPage,
                    onPressed: current > 0 ? () => step(-1) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('${current + 1} / $pages'),
                  IconButton(
                    tooltip: tr.msgNextPage,
                    onPressed: current + 1 < pages ? () => step(1) : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
            Expanded(
              child: !fresh
                  ? Center(child: Text(tr.msgWaitingForFreshFarmData))
                  : rows.isEmpty
                  ? Center(
                      child: Text(
                        running ? tr.msgNoActiveJobs : tr.msgNoPrinters,
                      ),
                    )
                  : GestureDetector(
                      onHorizontalDragEnd: (d) {
                        final v = d.primaryVelocity ?? 0;
                        if (v.abs() > 170) step(v < 0 ? 1 : -1);
                      },
                      child: SingleChildScrollView(
                        key: ValueKey((current, running)),
                        padding: const EdgeInsets.all(12),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final (i, p) in visible.indexed)
                              SizedBox(
                                key: ValueKey((
                                  p['id'],
                                  p['connector_identity'],
                                )),
                                width: width,
                                child: tile(p, i),
                              ),
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    ),
  );

  Widget tile(Json p, int i) {
    final on = p['connected'] == true;
    final identity = p['connector_identity'];
    final progress = (p['progress'] as num?)?.clamp(0, 100);
    final state = !on
        ? tr.msgOffline
        : switch (p['state']) {
            'PAUSE' => tr.msgPause,
            'RUNNING' => tr.msgPrinting111,
            'FAILED' || 'message' => tr.msgFailed,
            'IDLE' => tr.msgWaiting,
            'FINISH' => tr.msgCompleted,
            _ => tr.msgOther,
          };
    final color = !on
        ? dim
        : p['state'] == 'RUNNING'
        ? mint
        : ['PAUSE', 'FAILED', 'message'].contains(p['state'])
        ? amber
        : dim;
    return Material(
      color: panel,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: () => widget.openPrinter(p),
            child: Column(
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(
                    color: Colors.black54,
                    child:
                        !on || paused || identity is! String || identity.isEmpty
                        ? Center(
                            child: Text(
                              !on
                                  ? tr.msgOffline
                                  : paused
                                  ? tr.msgUpdatesPaused
                                  : tr.msgCameraUnavailable,
                              style: const TextStyle(color: dim),
                            ),
                          )
                        : CameraFrames(
                            api: widget.api,
                            id: p['id'],
                            identity: identity,
                            wallIndex: i,
                          ),
                  ),
                ),
                if (_printing(p) && progress != null)
                  LinearProgressIndicator(
                    value: progress / 100,
                    color: color,
                    minHeight: 3,
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p['name'],
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      Text(
                        '$state${_printing(p) && progress != null ? " · ${progress.round()}%" : ""}',
                        style: TextStyle(color: color),
                      ),
                      const Icon(Icons.chevron_right, color: dim, size: 20),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_printing(p))
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      job(p),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: dim),
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.layers_clear_outlined, size: 18),
                    label: Text(tr.msgSkip),
                    onPressed: () => showObjects(context, widget.api, p, () {
                      if (!mounted || !widget.fresh.value) return false;
                      final latest = widget.rows.firstWhereOrNull(
                        (r) => r['id'] == p['id'],
                      );
                      return latest != null &&
                          _printing(latest) &&
                          sameJob(p, latest);
                    }),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> showObjects(
  BuildContext context,
  BamDude api,
  Json printer,
  bool Function() current,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(builder: (_) => _Objects(api, printer, current)),
);

class _Objects extends StatefulWidget {
  const _Objects(this.api, this.printer, this.current);
  final BamDude api;
  final Json printer;
  final bool Function() current;
  @override
  State<_Objects> createState() => _ObjectsState();
}

class _ObjectsState extends State<_Objects> with WidgetsBindingObserver {
  Json get p => widget.printer;
  int get id => p['id'];
  String get identity => p['connector_identity'];
  String get path => 'printers/$id/print';
  Json? plate;
  Uint8List? top;
  String? message;
  bool busy = false;
  int epoch = 0;
  static FarmError get changed =>
      FarmError(tr.msgPrintChangedReopenTheObjectList, 409);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) epoch++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool valid(int token) =>
      mounted &&
      token == epoch &&
      widget.current() &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<Json> objects() async =>
      await widget.api.readPath('$path/objects', identity: identity) as Json;

  Future<void> checkJob(int token, Json data) async {
    final latest = (await widget.api.statuses([id])).singleOrNull;
    if (!valid(token) ||
        latest == null ||
        !_printing(latest) ||
        !sameJob(p, latest) ||
        data['is_printing'] != true ||
        data['total'] != latest['printable_objects_count']) {
      throw changed;
    }
    if (latest['skip_objects_supported'] != true) {
      throw FarmError(tr.msgObjectSkippingUnavailableForThisPlateCheck);
    }
  }

  Future<void> load() async {
    final token = epoch;
    try {
      if (!valid(token) ||
          !_printing(p) ||
          p['connector_identity'] is! String ||
          identity.isEmpty ||
          p['current_archive_id'] is! int ||
          p['current_archive_id'] <= 0) {
        throw FarmError(tr.msgCouldNotIdentifyTheCurrentJobRefresh);
      }
      // The first GET can repopulate object labels from the 3MF after a restart.
      final data = await objects();
      final parts = (data['objects'] as List).cast<Json>();
      if (parts.length != data['total'] ||
          parts.any(
            (o) =>
                o['id'] is! int ||
                o['skipped'] is! bool ||
                o['name'] is! String,
          ) ||
          parts.map((o) => o['id']).toSet().length != parts.length ||
          parts.where((o) => o['skipped'] == true).length !=
              data['skipped_count']) {
        throw changed;
      }
      if (parts.where((o) => o['skipped'] == false).length < 2) {
        throw FarmError(tr.msgAtLeastTwoActiveObjectsAreRequired);
      }
      if (!valid(token)) throw changed;
      if (data['positions_approximate'] == false && parts.any(_located)) {
        try {
          top = await widget.api.plateTop(id, identity);
        } catch (_) {
          /* Keep the ID list available without an image. */
        }
      }
      if (!valid(token)) throw changed;
      await checkJob(token, data);
      if (mounted) setState(() => plate = data);
    } catch (e) {
      if (mounted) setState(() => message = explain(e));
    }
  }

  bool _located(Json o) {
    final m = o['marker'];
    return o['x'] is num &&
        o['y'] is num &&
        m is Json &&
        ['x', 'y'].every((k) => m[k] is num && m[k] >= 0 && m[k] <= 100);
  }

  Future<void> select(Json object) async {
    if (busy) return;
    final token = epoch;
    final oid = object['id'] as int;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr.msgSkipObject((oid).toString())),
        scrollable: true,
        content: Text(
          tr.msgCheckTheNumberOnThePrinterScreen(
            (p["name"]).toString(),
            (job(p)).toString(),
            (oid).toString(),
            (object["name"]).toString(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr.msgBack),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: amber),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr.msgSkip125((oid).toString())),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => busy = true);
    bool sent = false, accepted = false;
    try {
      final clock = Stopwatch()..start();
      bool active() => valid(token) && clock.elapsed.inSeconds < 6;
      if (!active()) throw changed;
      final latest = await objects();
      if (!active() || !const DeepCollectionEquality().equals(plate, latest)) {
        throw changed;
      }
      await checkJob(token, latest);
      if (!active()) throw changed;
      sent = true;
      final response = await widget.api.postIds(
        '$path/skip-objects',
        [oid],
        identity: identity,
        active: active,
      );
      if (response['success'] != true) throw const FormatException();
      accepted = true;
      // The POST echoes the requested IDs. Only a separate GET reflects s_obj.
      for (final delay in [1, 2]) {
        await Future<void>.delayed(Duration(seconds: delay));
        if (!valid(token)) break;
        final readback = await objects();
        await checkJob(token, readback);
        if ((readback['objects'] as List).any(
          (o) => o['id'] == oid && o['skipped'] == true,
        )) {
          message = tr.msgPrinterConfirmedSkippingObject((oid).toString());
          break;
        }
      }
      message ??= tr.msgCommandSentSkippingIsStillUnconfirmedCheck(
        (oid).toString(),
      );
    } catch (e) {
      message =
          !sent || (!accepted && e is FarmError && (e.status ?? 500) < 500)
          ? explain(e)
          : tr.msgOutcomeUnknownCheckThePrinterBeforeContinuing;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget map(List<Json> parts) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: AspectRatio(
        aspectRatio: 1,
        child: InteractiveViewer(
          maxScale: 6,
          child: Image.memory(
            top!,
            fit: BoxFit.fill,
            errorBuilder: (_, _, _) =>
                Center(child: Text(tr.msgNoImageAvailableCheckNumbersOnThe)),
            frameBuilder: (context, child, frame, _) => frame == null
                ? const SizedBox.shrink()
                : LayoutBuilder(
                    builder: (context, box) => Stack(
                      fit: StackFit.expand,
                      children: [
                        child,
                        for (final o in parts.where(_located))
                          Positioned(
                            left: box.maxWidth * o['marker']['x'] / 100 - 15,
                            top: box.maxHeight * o['marker']['y'] / 100 - 15,
                            width: 30,
                            height: 30,
                            child: Material(
                              color: o['skipped'] == true ? dim : mint,
                              shape: const CircleBorder(
                                side: BorderSide(color: Colors.black),
                              ),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: o['skipped'] == true
                                    ? null
                                    : () => select(o),
                                child: Center(
                                  child: FittedBox(
                                    child: Text(
                                      '${o["id"]}',
                                      style: TextStyle(
                                        color: Colors.black,
                                        fontWeight: FontWeight.bold,
                                        decoration: o['skipped'] == true
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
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

  @override
  Widget build(BuildContext context) {
    final parts = (plate?['objects'] as List?)?.cast<Json>() ?? [];
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr.msgObjects((p["name"]).toString())),
          automaticallyImplyLeading: !busy,
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: message != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(message!, textAlign: TextAlign.center),
                    )
                  : busy || plate == null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 18),
                        Text(
                          busy
                              ? tr.msgCheckingSkipStatus
                              : tr.msgLoadingObjects,
                        ),
                      ],
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Text(
                          job(p),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          tr.msgSkippedOf(
                            (plate!["skipped_count"]).toString(),
                            (parts.length).toString(),
                          ),
                          style: const TextStyle(color: dim),
                        ),
                        const SizedBox(height: 10),
                        if (top != null) ...[
                          map(parts),
                          Text(
                            tr.msgTopViewPinchToZoom,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: dim),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Text(
                          top == null
                              ? tr.msgNoPreciseMapCheckIDsOnThe
                              : tr.msgSelectOneObjectOnTheMapOr,
                          style: const TextStyle(color: amber),
                        ),
                        const SizedBox(height: 10),
                        for (final o in parts)
                          Card(
                            color: panel,
                            child: ListTile(
                              enabled: o['skipped'] == false,
                              leading: Text(
                                '№${o["id"]}',
                                style: TextStyle(
                                  color: o['skipped'] == true ? dim : mint,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              title: Text(o['name']),
                              trailing: o['skipped'] == true
                                  ? const Icon(Icons.block)
                                  : const Icon(Icons.chevron_right),
                              subtitle: o['skipped'] == true
                                  ? Text(tr.msgSkipped)
                                  : null,
                              onTap: () => select(o),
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
