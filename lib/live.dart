import 'language.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'alerts.dart';
import 'brief.dart';
import 'walk.dart';
import 'cameras.dart';
import 'orders.dart';
import 'labels.dart';
import 'apple_activity.dart';
import 'queue_page.dart';
import 'catalog.dart';
import 'stock.dart';
import 'connect.dart' show vault;

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import 'bamdude.dart';
import 'main.dart' show mint, amber, dim, panel;
import 'review.dart';
import 'printer.dart';

enum Group {
  ready(Color(0xffc3acff)),
  attention(amber),
  printing(mint),
  idle(Color(0xff8cbaff)),
  offline(dim);

  const Group(this.color);
  String get title => switch (this) {
    ready => tr.msgReady,
    attention => tr.msgAlerts,
    printing => tr.msgPrinting225,
    idle => tr.msgIdle,
    offline => tr.msgOffline,
  };
  final Color color;
}

Group groupOf(Json p) {
  if (p['connected'] != true) return Group.offline;
  if (['PAUSE', 'FAILED', 'ERROR'].contains(p['state']) ||
      (p['hms_errors'] as List?)?.isNotEmpty == true) {
    return Group.attention;
  }
  if (canReview(p)) return Group.ready;
  if (p['state'] == 'RUNNING') return Group.printing;
  if (['IDLE', 'FINISH'].contains(p['state'])) return Group.idle;
  return Group.attention;
}

String remaining(num minutes) {
  final m = minutes.ceil();
  return m < 60
      ? tr.msgMin((m).toString())
      : tr.msgHMin((m ~/ 60).toString(), (m % 60).toString());
}

class LiveFarm extends StatefulWidget {
  const LiveFarm({
    super.key,
    required this.api,
    required this.interval,
    required this.save,
    required this.disconnect,
    required this.onInterval,
  });
  final BamDude api;
  final int interval;
  final Future<void> Function(BamDude) save;
  final Future<void> Function() disconnect;
  final ValueChanged<int> onInterval;
  @override
  State<LiveFarm> createState() => _LiveFarmState();
}

class _LiveFarmState extends State<LiveFarm> with WidgetsBindingObserver {
  List<Json> rows = [];
  List<int> ids = [];
  Group? filter;
  Timer? timer;
  DateTime? last, listed;
  bool loading = false, active = true, writing = false;
  bool reviewing = false;
  final reviewReady = ValueNotifier<bool?>(false);
  final pageKey = GlobalKey();
  bool refreshPending = false, relistPending = false;
  int statusRevision = 0;
  String? storageWarning;
  // Called when either the REST snapshot or a live event changes the open plate.
  void Function()? checkReview;
  int generation = 0;
  String? error, notice;
  final fresh = ValueNotifier(false);
  final selected = ValueNotifier<Json?>(null);
  Json? opened;
  WebSocket? socket;
  int? connecting;
  Timer? paint;
  final pending = <int, Json>{};
  int tab = 0;
  List<int> route = [];
  final log = <String>[];
  bool apple = false, appleSupported = false;
  int readyThreshold = 0, etaThreshold = 0;
  bool outages = false;
  void record(String text) {
    if (!mounted) return;
    log.insert(0, '${hour(DateTime.now())} · $text');
    if (log.length > 80) log.removeLast();
  }

  Json? current(int id) => rows.firstWhereOrNull((p) => p['id'] == id);
  Future<void> walk() async {
    if (writing || !fresh.value || !active) return;
    final candidates = rackOrder(rows.where(canReview).toList(), route);
    if (candidates.isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WalkPage(
          api: widget.api,
          candidates: candidates,
          current: current,
          fresh: fresh,
          record: record,
        ),
      ),
    );
    if (mounted) await refresh(reload: true);
  }

  Future<void> arrange() async {
    final order = await Navigator.push<List<int>>(
      context,
      MaterialPageRoute(builder: (_) => RackPage(rackOrder(rows, route))),
    );
    if (!mounted || order == null) return;
    setState(() => route = order);
    try {
      await vault.write(key: routeKey(widget.api), value: jsonEncode(order));
    } catch (_) {
      if (mounted) {
        setState(() => notice = tr.msgThisOrderWillResetWhenYouClose);
      }
    }
  }

  void brief(int section) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            BriefPage(widget.api, rows.toList(), section, details, () {
              if (mounted) setState(() => tab = 1);
            }),
      ),
    );
  }

  Future<void> scan() async {
    final t = await Navigator.push<TagTarget>(
      context,
      MaterialPageRoute(builder: (_) => LabelReader(widget.api.server)),
    );
    if (!mounted || t == null) return;
    if (t.type == 'projects') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              OrdersPage(api: widget.api, fresh: fresh, initialId: t.id),
        ),
      );
    } else {
      final p = current(t.id);
      if (p != null) {
        await details(p);
      } else if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr.msgPrinterUnavailable)));
      }
    }
  }

  bool glass = true, alerts = false, photos = false, backgroundSync = false;
  Future<void> prefs() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final v = await Future.wait([
        for (final k in [
          glassKey,
          alertKey,
          photoKey,
          bgKey,
          routeKey(widget.api),
          'activity.enabled',
          readyKey,
          etaKey,
          offlineKey,
        ])
          vault.read(key: k),
      ]);
      final supported = await appleActivityAvailable();
      if (mounted) {
        setState(() {
          glass = v[0] != 'false';
          alerts = v[1] == 'true';
          photos = v[2] == 'true';
          route = (jsonDecode(v[4] ?? '[]') as List).cast<int>();
          appleSupported = supported;
          apple = supported && v[5] == 'true';
          readyThreshold = int.tryParse(v[6] ?? '') ?? 0;
          etaThreshold = int.tryParse(v[7] ?? '') ?? 0;
          outages = v[8] == 'true';
          backgroundSync =
              v[3] == 'true' && widget.api.server.scheme == 'https';
        });
      }
    } catch (_) {}
  }

  void onTapAlert() {
    if (mounted && active) refresh(reload: true);
  }

  void showAlertTarget() {
    final target = requested.value;
    if (target == null ||
        !active ||
        !fresh.value ||
        writing ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    requested.value = null;
    if (target.owner != widget.api.sessionId) return;
    final p = rows.firstWhereOrNull((p) => p['id'] == target.id);
    if (p == null) return;
    if (target.review && canReview(p)) {
      review(p);
    } else {
      details(p);
    }
  }

  void syncDetail() {
    if (opened == null) return;
    selected.value = fresh.value
        ? rows
              .where(
                (p) =>
                    p['id'] == opened!['id'] &&
                    p['connector_identity'] == opened!['connector_identity'] &&
                    p['name'] == opened!['name'],
              )
              .firstOrNull
        : null;
  }

  Future<void> details(Json row) async {
    if (opened != null || writing) return;
    opened = row;
    syncDetail();
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PrinterPage(
          initial: row,
          printer: selected,
          api: widget.api,
          refresh: () => refresh(reload: true),
        ),
      ),
    );
    if (!mounted) return;
    final latest = selected.value;
    opened = null;
    selected.value = null;
    if (result == true && latest != null && canReview(latest)) {
      await review(latest);
    }
  }

  void stopEvents() {
    paint?.cancel();
    paint = null;
    pending.clear();
    final old = socket;
    socket = null;
    old?.close();
  }

  void flush() {
    paint?.cancel();
    paint = null;
    if (!mounted || !active || !fresh.value || pending.isEmpty) {
      pending.clear();
      return;
    }
    bool jobChanged = false;
    for (final pair in rows.indexed) {
      final before = pair.$2;
      final patch = pending[before['id']];
      if (patch != null) {
        final after = mergeStatus(before, patch);
        rows[pair.$1] = after;
        if (!sameJob(before, after)) jobChanged = true;
      }
    }
    pending.clear();
    if (jobChanged) statusRevision++;
    checkReview?.call();
    syncDetail();
    if (jobChanged) unawaited(refresh());
    setState(() => last = DateTime.now());
    if (fresh.value) unawaited(report(widget.api, rows.toList()));
  }

  Future<void> listen(int run) async {
    if (socket != null ||
        connecting == run ||
        (widget.api.key.isEmpty && widget.api.access.isEmpty)) {
      return;
    }
    connecting = run;
    WebSocket? ws;
    try {
      ws = await widget.api.events();
      if (!mounted || !active || generation != run || !fresh.value) return;
      setState(() => socket = ws);
      await for (final raw in ws) {
        if (!mounted || run != generation || !active || socket != ws) break;
        if (raw is! String) continue;
        final event = jsonDecode(raw) as Json;
        if (event['type'] == 'initial_status_complete') {
          flush();
          if (event['bootstrap_id'] != null) {
            ws.add(
              jsonEncode({
                'type': 'initial_status_applied',
                'bootstrap_id': event['bootstrap_id'],
              }),
            );
          }
        }
        final id = event['printer_id'];
        if (event['type'] != 'printer_status' ||
            id is! int ||
            event['data'] is! Json ||
            !ids.contains(id)) {
          continue;
        }
        pending[id] = {...?pending[id], ...event['data'] as Json};
        paint ??= Timer(const Duration(milliseconds: 350), flush);
      }
    } catch (_) {
      // REST remains active. Retry once on the next successful refresh.
    } finally {
      if (connecting == run) connecting = null;
      if (mounted && socket == ws && ws != null) {
        setState(stopEvents);
      } else {
        ws?.close();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    requested.addListener(onTapAlert);
    prefs();
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    requested.removeListener(onTapAlert);
    stopEvents();
    selected.dispose();
    timer?.cancel();
    reviewReady.dispose();
    fresh.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (!active) {
      generation++;
      stopEvents();
      selected.value = null;
      timer?.cancel();
      fresh.value = false;
    } else if (!loading) {
      refresh();
    }
  }

  Future<void> refresh({bool reload = false}) async {
    if (!mounted || !active) return;
    if (loading) {
      refreshPending = true;
      relistPending = relistPending || reload;
      return;
    }
    timer?.cancel();
    final revision = statusRevision;
    final run = generation;
    setState(() => loading = true);
    try {
      if (reload ||
          ids.isEmpty ||
          listed == null ||
          DateTime.now().difference(listed!).inMinutes >= 3) {
        ids = await widget.api.printers();
        listed = DateTime.now();
      }
      final data = await widget.api.statuses(ids);
      if (!mounted || run != generation) return;
      try {
        await widget.save(widget.api);
        storageWarning = null;
      } catch (_) {
        storageWarning = tr.sessionStorageError;
      }
      if (!mounted || run != generation || revision != statusRevision) return;
      rows = data..sort((a, b) => compareNatural(a['name'], b['name']));
      error = rows.isEmpty ? tr.msgNoAvailablePrinters : null;
      if (rows.length != ids.length) {
        listed = null;
        error = tr.msgReceivedOnlyOfStatuses(
          (data.length).toString(),
          (ids.length).toString(),
        );
      }
      last = DateTime.now();
      fresh.value = error == null;
      checkReview?.call();
      syncDetail();
      if (fresh.value) {
        unawaited(listen(run));
        unawaited(report(widget.api, rows.toList()));
        if (apple) unawaited(updateAppleActivity(rows.toList()));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showAlertTarget();
        });
      }
      if (!rows.any((p) => groupOf(p) == filter)) filter = null;
    } catch (e) {
      if (!mounted || run != generation) return;
      if (revision != statusRevision) return;
      error = explain(e);
      fresh.value = false;
      syncDetail();
      stopEvents();
    } finally {
      if (mounted) {
        setState(() => loading = false);
        if (active) {
          final again = refreshPending || run != generation;
          final relist = relistPending;
          refreshPending = relistPending = false;
          timer = Timer(
            again ? Duration.zero : Duration(seconds: widget.interval),
            () => refresh(reload: relist),
          );
        }
      }
    }
  }

  Future<void> review(Json row) async {
    if (writing || !fresh.value || !active) return;
    final id = row['id'] as int;
    var run = generation;
    bool samePlate() =>
        mounted &&
        active &&
        fresh.value &&
        rows.any(
          (r) =>
              r['id'] == id &&
              r['name'] == row['name'] &&
              r['connector_identity'] == row['connector_identity'] &&
              canReview(r),
        );
    bool stillReady() => samePlate() && run == generation;
    setState(() {
      writing = true;
      notice = null;
    });
    try {
      final p = await widget.api.waiting(id);
      if (!stillReady()) {
        throw FarmError(tr.msgRefreshAndReopenThePrint);
      }
      if (p.gateToken == null) {
        throw FarmError(tr.msgMissingWaitingPrintIDCheckThePrint);
      }
      if (!mounted) return;
      setState(() => reviewing = true);
      var recheck = false;
      var checking = false;
      var invalidated = false;
      int checks = 0;
      reviewReady.value = true;
      void verify() async {
        if (!mounted || !reviewing || invalidated) return;
        if (!fresh.value) {
          checks++;
          checking = false;
          recheck = true;
          reviewReady.value = false;
          return;
        }
        if (!samePlate()) {
          invalidated = true;
          reviewReady.value = null;
          return;
        }
        if (!recheck || checking) return;
        checking = true;
        final attempt = ++checks;
        try {
          final latest = await widget.api.waiting(id);
          if (!mounted ||
              !reviewing ||
              attempt != checks ||
              invalidated ||
              !samePlate()) {
            return;
          }
          invalidated = !p.matches(latest);
          if (!invalidated) run = generation;
          recheck = false;
          reviewReady.value = invalidated ? null : true;
        } catch (_) {
          // Keep the draft locked and retry on the next fresh snapshot.
        } finally {
          if (attempt == checks) checking = false;
        }
      }

      checkReview = verify;
      fresh.addListener(verify);
      final result =
          await showModalBottomSheet<({List<int>? counts})>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (ctx) => SafeArea(
              child: ValueListenableBuilder(
                valueListenable: reviewReady,
                builder: (_, ok, child) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (ok != true)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          invalidated
                              ? tr.msgStatusChangedCloseAndReopenThePrint
                              : tr.resumeDraft,
                        ),
                      ),
                    Flexible(
                      child: Visibility(
                        visible: ok == true,
                        maintainState: true,
                        child: child!,
                      ),
                    ),
                  ],
                ),
                child: Review(
                  name: row['name'],
                  print: p,
                  live: true,
                  onClose: () => Navigator.pop(ctx),
                  onConfirm: (v) {
                    if (ModalRoute.of(ctx)?.isCurrent == true &&
                        reviewReady.value == true &&
                        stillReady()) {
                      Navigator.pop(ctx, (counts: v));
                    } else {
                      reviewReady.value = false;
                    }
                  },
                ),
              ),
            ),
          ).whenComplete(() {
            checks++;
            checkReview = null;
            fresh.removeListener(verify);
          });
      if (result == null || !mounted) return;
      setState(() => reviewing = false);
      if (!stillReady()) throw FarmError(tr.msgRefreshFarmStatus);
      final refused = await widget.api.clear(
        id,
        p,
        result.counts,
        active: stillReady,
      );
      final bad = result.counts?.sum;
      notice =
          tr.msgPlateCleared(
            (row["name"]).toString(),
            (bad == null ? tr.msgUngraded : tr.msgDefects((bad).toString()))
                .toString(),
          ) +
          (refused > 0
              ? tr.msgCheckInventoryManuallyUnadjustedItems(refused.toString())
              : '');
      record(notice!);
    } catch (e) {
      notice = '${row["name"]} · ${explain(e)}';
    } finally {
      if (mounted) {
        fresh.value = false;
        setState(() {
          writing = false;
          reviewing = false;
        });
        statusRevision++;
        await refresh();
      }
    }
  }

  Future<void> settings() async {
    var interval = widget.interval;
    var useGlass = glass, enable = alerts, images = photos, bg = backgroundSync;
    var useActivity = apple,
        threshold = readyThreshold,
        soon = etaThreshold,
        offline = outages;
    final https = widget.api.server.scheme == 'https';
    final change = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: StatefulBuilder(
            builder: (ctx, update) {
              Localizations.localeOf(ctx);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr.msgSettings,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Text(widget.api.server.origin),
                  const LanguageMenu(),
                  Text(
                    widget.api.key.isEmpty ? tr.msgAccount : tr.msgAPIKey,
                    style: const TextStyle(color: dim),
                  ),
                  const SizedBox(height: 18),
                  Text(tr.msgRefreshStatusEvery),
                  const SizedBox(height: 8),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      for (final s in [10, 20, 60])
                        ButtonSegment(
                          value: s,
                          label: Text(tr.msgS((s).toString())),
                        ),
                    ],
                    selected: {interval},
                    onSelectionChanged: (s) => update(() => interval = s.first),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr.msgGlassNavigation),
                    value: useGlass,
                    onChanged: (v) => update(() => useGlass = v),
                  ),
                  if (Platform.isIOS)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Live Activity · Dynamic Island'),
                      subtitle: Text(
                        appleSupported
                            ? tr.msgLockScreenStatusUpdatesWhileTheApp
                            : tr.msgRequiresTheLiveActivityExtensionAndIOS,
                      ),
                      value: useActivity,
                      onChanged: appleSupported
                          ? (v) => update(() => useActivity = v)
                          : null,
                    ),
                  if (Platform.isAndroid) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr.msgPrintNotifications),
                      subtitle: Text(tr.msgNotifyOnCompletionPauseOrError),
                      value: enable,
                      onChanged: (v) => update(() => enable = v),
                    ),
                    if (enable) ...[
                      DropdownButtonFormField<int>(
                        initialValue: threshold,
                        decoration: InputDecoration(
                          labelText: tr.msgReadyPlatesForARound,
                        ),
                        items: [
                          for (final n in [0, 2, 3, 5, 8, 10])
                            DropdownMenuItem(
                              value: n,
                              child: Text(
                                n == 0
                                    ? tr.msgOff
                                    : tr.msgAtLeastPlates((n).toString()),
                              ),
                            ),
                        ],
                        onChanged: (n) => update(() => threshold = n ?? 0),
                      ),
                      DropdownButtonFormField<int>(
                        initialValue: soon,
                        decoration: InputDecoration(
                          labelText: tr.msgFinishingSoon,
                        ),
                        items: [
                          for (final n in [0, 10, 15, 30, 60])
                            DropdownMenuItem(
                              value: n,
                              child: Text(
                                n == 0
                                    ? tr.msgOff
                                    : tr.msgMinAhead((n).toString()),
                              ),
                            ),
                        ],
                        onChanged: (n) => update(() => soon = n ?? 0),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr.msgPrinterDisconnected),
                        value: offline,
                        onChanged: (v) => update(() => offline = v),
                      ),
                    ],
                    if (enable)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr.msgPhotoWithNotification),
                        subtitle: Text(tr.msgTakingASnapshotMayTurnOnThe),
                        value: images,
                        onChanged: (v) => update(() => images = v),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr.msgBackgroundRefresh),
                      subtitle: Text(
                        https
                            ? tr.msgWidgetAndEvents15MinOrLonger
                            : tr.msgBackgroundUpdatesRequireHTTPSTheWidgetAnd,
                      ),
                      value: bg,
                      onChanged: https ? (v) => update(() => bg = v) : null,
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, interval),
                    child: Text(tr.msgSave),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, -1),
                    child: Text(tr.msgSignOutOrSwitchServer),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (!mounted || change == null) return;
    if (change < 0) {
      generation++;
      active = false;
      stopEvents();
      timer?.cancel();
      await endAppleActivity();
      await widget.disconnect();
      return;
    }
    setState(() {
      glass = useGlass;
      apple = useActivity;
      readyThreshold = threshold;
      etaThreshold = soon;
      outages = offline;
    });
    if (!apple) await endAppleActivity();
    widget.onInterval(change);
    try {
      await vault.write(key: glassKey, value: '$glass');
      if (Platform.isIOS) {
        await vault.write(key: 'activity.enabled', value: '$apple');
      }
      if (Platform.isAndroid) {
        await vault.write(key: readyKey, value: '$threshold');
        await vault.write(key: etaKey, value: '$soon');
        await vault.write(key: offlineKey, value: '$offline');
      }
      if (enable != alerts || images != photos || bg != backgroundSync) {
        await configureAlerts(enable, images, bg);
        await prefs();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(explain(e))));
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) refresh(reload: true);
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => layout(context, bounds.maxWidth),
  );
  Widget layout(BuildContext context, double width) {
    Localizations.localeOf(context);
    const icons = [
      Icons.layers_rounded,
      Icons.format_list_numbered,
      Icons.videocam_outlined,
      Icons.inventory_2_outlined,
      Icons.more_horiz,
    ];
    final names = [
      tr.msgOverview,
      tr.msgQueues,
      tr.msgCameras,
      tr.msgOrders,
      tr.msgMore264,
    ];
    final wide = width >= 740;
    final page = KeyedSubtree(
      key: pageKey,
      child: switch (tab) {
        1 => QueuePage(
          widget.api,
          fresh.value ? rows : [],
          details,
          () => refresh(reload: true),
        ),
        2 => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: glass && !wide ? 84 : 0),
            child: CameraWall(
              api: widget.api,
              rows: rows,
              fresh: fresh,
              openPrinter: details,
            ),
          ),
        ),
        3 => OrdersPage(api: widget.api, fresh: fresh),
        4 => more(),
        _ => overview(context),
      },
    );
    void select(int i) {
      if (!writing) setState(() => tab = i);
    }

    if (wide) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              NavigationRail(
                labelType: NavigationRailLabelType.all,
                selectedIndex: tab,
                onDestinationSelected: select,
                destinations: [
                  for (int i = 0; i < names.length; i++)
                    NavigationRailDestination(
                      icon: Icon(icons[i]),
                      label: Text(names[i]),
                    ),
                ],
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: tab == 2 || tab == 0 ? 1280 : 960,
                    ),
                    child: page,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final bar = NavigationBar(
      labelBehavior: width < 460
          ? NavigationDestinationLabelBehavior.onlyShowSelected
          : NavigationDestinationLabelBehavior.alwaysShow,
      height: 66,
      backgroundColor: glass ? const Color(0xc61e282e) : panel,
      indicatorColor: const Color(0xff275248),
      selectedIndex: tab,
      onDestinationSelected: select,
      destinations: [
        for (int i = 0; i < names.length; i++)
          NavigationDestination(
            icon: Icon(icons[i], color: i == tab ? mint : dim),
            label: names[i],
          ),
      ],
    );
    return Scaffold(
      extendBody: glass,
      body: page,
      bottomNavigationBar: glass
          ? SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(color: Colors.white24),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(32),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: bar,
                  ),
                ),
              ),
            )
          : bar,
    );
  }

  Widget more() {
    void push(Widget page) =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: Text(tr.msgMore264)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 130),
          children: [
            for (final (name, icon, action)
                in <(String, IconData, VoidCallback)>[
                  (
                    tr.msgFiles,
                    Icons.folder_outlined,
                    () => push(CatalogPage(widget.api)),
                  ),
                  (
                    tr.msgInventory,
                    Icons.album_outlined,
                    () => push(StockPage(widget.api)),
                  ),
                  (tr.msgPlanAndTasks, Icons.checklist_rounded, () => brief(0)),
                  (tr.msgRoundOrder, Icons.route_outlined, arrange),
                  (tr.msgScanTag, Icons.qr_code_scanner, scan),
                  (
                    tr.msgPrinterQRCodes,
                    Icons.qr_code,
                    () => push(
                      Scaffold(
                        appBar: AppBar(title: Text(tr.msgPrinterQRCodes)),
                        body: ListView(
                          children: [
                            for (final p in rackOrder(rows, route))
                              ListTile(
                                title: Text(p['name']),
                                trailing: const Icon(Icons.qr_code),
                                onTap: () => showTag(
                                  context,
                                  widget.api.server,
                                  'printers',
                                  p['id'],
                                  p['name'],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  (tr.msgSettings, Icons.tune, settings),
                ])
              Card(
                child: ListTile(
                  leading: Icon(icon, color: mint),
                  title: Text(name),
                  trailing: const Icon(Icons.chevron_right, color: dim),
                  onTap: action,
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(6, 18, 6, 6),
              child: Text(
                tr.msgCollectionsThisSession,
                style: TextStyle(color: dim, fontSize: 16),
              ),
            ),
            if (log.isEmpty)
              ListTile(title: Text(tr.msgNoNewEntries))
            else
              for (final entry in log) ListTile(title: Text(entry)),
          ],
        ),
      ),
    );
  }

  Widget overview(BuildContext context) {
    final groups = groupBy(rows, groupOf);
    final stamp = last?.toLocal().toString().substring(11, 19);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1140),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: LayoutBuilder(
                    builder: (_, size) => Row(
                      children: [
                        if (size.maxWidth > 270)
                          const Icon(
                            Icons.layers_rounded,
                            color: mint,
                            size: 26,
                          ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'BamDude',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (stamp != null && size.maxWidth > 295)
                          Text(
                            '${socket == null ? "" : "● "}$stamp',
                            style: TextStyle(
                              color: error == null ? mint : amber,
                              fontSize: 13,
                            ),
                          ),
                        IconButton(
                          tooltip: tr.msgRefresh,
                          onPressed: loading || writing
                              ? null
                              : () => refresh(reload: true),
                          icon: const Icon(Icons.refresh),
                        ),
                        IconButton(
                          tooltip: tr.msgSettings,
                          onPressed: writing ? null : settings,
                          icon: const Icon(Icons.settings_outlined),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  height: 2,
                  child: loading || (writing && !reviewing)
                      ? const LinearProgressIndicator()
                      : null,
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => refresh(reload: true),
                    child: ListView(
                      scrollCacheExtent: const ScrollCacheExtent.pixels(900),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 124),
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                tr.msgFarm,
                                style: TextStyle(
                                  fontSize: 31,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Text(
                              tr.msgPrinters((rows.length).toString()),
                              style: const TextStyle(color: dim),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (rows.isNotEmpty && fresh.value && last != null)
                          ShiftCard(
                            rows: rows,
                            ready: rows.where(canReview).length,
                            onWalk: writing ? null : walk,
                            onOpen: brief,
                            sort: arrange,
                            stamp: last!,
                          ),
                        if (error != null)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                children: [
                                  Text(
                                    '${rows.isNotEmpty ? tr.msgStaleData : ""}$error',
                                    style: const TextStyle(color: amber),
                                  ),
                                  TextButton(
                                    onPressed: loading
                                        ? null
                                        : () => refresh(reload: true),
                                    child: Text(tr.msgTryAgain),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (storageWarning != null)
                          ListTile(
                            title: Text(
                              storageWarning!,
                              style: const TextStyle(color: amber),
                            ),
                          ),
                        if (notice != null)
                          Card(
                            child: ListTile(
                              title: Text(notice!),
                              trailing: IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(() => notice = null),
                              ),
                            ),
                          ),
                        if (rows.isNotEmpty)
                          Row(
                            children: [
                              for (final g in Group.values)
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                    child: Material(
                                      color: filter == g
                                          ? g.color.withValues(alpha: .18)
                                          : panel,
                                      borderRadius: BorderRadius.circular(12),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: () => setState(
                                          () => filter = filter == g ? null : g,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 10,
                                            horizontal: 2,
                                          ),
                                          child: Column(
                                            children: [
                                              Text(
                                                '${groups[g]?.length ?? 0}',
                                                style: TextStyle(
                                                  color: g.color,
                                                  fontSize: 22,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              FittedBox(
                                                child: Text(
                                                  g.title,
                                                  style: const TextStyle(
                                                    fontSize: 12,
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
                            ],
                          ),
                        if (filter != null && !groups.containsKey(filter))
                          TextButton(
                            onPressed: () => setState(() => filter = null),
                            child: Text(tr.msgNoPrintersShowAll),
                          ),
                        for (final g in Group.values)
                          if ((filter == null || filter == g) &&
                              groups.containsKey(g)) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
                              child: Text(
                                '${g == Group.ready ? tr.msgCollectPrint : g.title} · ${groups[g]!.length}',
                                style: TextStyle(
                                  color: g.color,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            LayoutBuilder(
                              builder: (context, size) {
                                final minWidth =
                                    340 *
                                    MediaQuery.textScalerOf(context).scale(16) /
                                    16;
                                final columns =
                                    ((size.maxWidth + 10) / (minWidth + 10))
                                        .floor()
                                        .clamp(1, 3);
                                return Wrap(
                                  spacing: 10,
                                  children: [
                                    for (final p in groups[g]!)
                                      SizedBox(
                                        width:
                                            (size.maxWidth -
                                                10 * (columns - 1)) /
                                            columns,
                                        child: tile(p, g),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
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

  Widget tile(Json row, Group g) {
    final progress = (row['progress'] as num?)?.clamp(0, 100);
    final minutes = row['remaining_time'] as num?;
    final task =
        row['subtask_name'] ?? row['current_print'] ?? row['gcode_file'];
    final running = row['state'] == 'RUNNING' || row['state'] == 'PAUSE';
    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: writing ? null : () => details(row),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.print_outlined, color: g.color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      row['name'],
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  Text(
                    row['state'] == 'PAUSE'
                        ? tr.msgPause
                        : row['state'] == 'FAILED'
                        ? tr.msgFailed
                        : g == Group.printing
                        ? tr.msgPrinting111
                        : g.title,
                    style: TextStyle(color: g.color),
                  ),
                  const Icon(Icons.chevron_right, color: dim, size: 20),
                ],
              ),
              if (task is String &&
                  task.isNotEmpty &&
                  (running || canReview(row)))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    task,
                    style: const TextStyle(color: dim, fontSize: 13),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (running && progress != null && g != Group.offline)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Text('${progress.round()}%'),
                      const SizedBox(width: 10),
                      Expanded(
                        child: LinearProgressIndicator(
                          value: progress / 100,
                          color: g.color,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      if (minutes != null && minutes > 0)
                        Text('   ${remaining(minutes)}'),
                    ],
                  ),
                ),
              if (canReview(row)) ...[
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: writing || !fresh.value ? null : () => review(row),
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: Text(tr.msgCollectPrint275),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Json mergeStatus(Json original, Json event) {
  if (event['connector_identity'] != null &&
      event['connector_identity'] != original['connector_identity']) {
    return original;
  }
  final result = {
    ...original,
    for (final field in const [
      'connected',
      'state',
      'current_print',
      'subtask_name',
      'gcode_file',
      'progress',
      'remaining_time',
      'layer_num',
      'total_layers',
      'temperatures',
      'temperature_limits',
      'ams',
      'vt_tray',
      'hms_errors',
      'has_chamber_light',
      'chamber_light',
      'awaiting_plate_clear',
      'repeat_available',
      'supports_chamber_heater',
    ])
      if (event.containsKey(field)) field: event[field],
  };
  if (result['subtask_name'] != original['subtask_name'] ||
      result['gcode_file'] != original['gcode_file']) {
    result['current_archive_id'] = null;
    result['cover_url'] = null;
  }
  if (event.containsKey('current_archive_id')) {
    result['current_archive_id'] = event['current_archive_id'];
  }
  return result;
}
