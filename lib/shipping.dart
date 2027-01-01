import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import 'actions.dart';
import 'bamdude.dart';
import 'language.dart';

part 'dispatches.dart';

const _np = 'nova-poshta';
const _uuid = Uuid();
final _number = RegExp(r'^[0-9]{14}$');
String _join(Iterable<Object?> values) =>
    values.where((v) => v != null && v != '').join(' · ');

// The server computes can_receive for each item, accounting for other lines,
// previous receipts and defects. Kits that still need assembly stay separate.
int inPlan(Json item) =>
    ((item['held'] as int) + (item['can_receive'] as int? ?? 0)).clamp(
      0,
      1000000,
    );

int issueLimit(Json item) {
  final ready = inPlan(item);
  final ordered = item['ordered'];
  final over = item['over'];
  if (item['mode'] != 'product' ||
      ordered is! int ||
      over is! int ||
      over <= 0 ||
      ordered < 1 ||
      ordered >= 1000000 ||
      item['issued'] != ordered - ready ||
      item['can_assemble'] != 0) {
    return ready;
  }
  return ready + over.clamp(0, 1000000 - ordered);
}

int _toReceive(Json item, int units) =>
    (units - (item['held'] as int)).clamp(0, units);

String issueBreakdown(Json order, Json item, int units) {
  final receive = _toReceive(item, units);
  final extra = units - inPlan(item);
  return [
    tr.issueSources('${units - receive}', '$receive'),
    if (extra > 0) ...[
      tr.issueOver(
        '${item['ordered']}',
        '${item['ordered'] + extra}',
        '$extra',
      ),
      if (order['drukarmy_request_id'] != null) tr.issueTake('$extra'),
    ],
  ].join('\n');
}

// Called only after confirming and validating the original order + stock snapshot.
// A line edit is a separate commit. Never repeat it or undo another operator's work.
Future<void> prepareIssue(
  BamDude api,
  Json order,
  Json state,
  Json line,
  int units,
  Active active,
  ValueNotifier<int> countdown,
) async {
  final extra = units - inPlan(line);
  final linked = order['drukarmy_request_id'] != null;
  if (extra <= 0 && !linked) return;
  final path = "projects/${order['id']}";
  final daPath = "drukarmy/orders/${order['id']}";
  final pending = FarmError(tr.issuePending, 409);
  const eq = DeepCollectionEquality();
  final session = api.sessionId;
  bool ready() => active() && session == api.sessionId && countdown.value >= 0;
  if (extra <= 0) {
    // A previous increase may still be waiting for DrukArmy after a disconnect.
    if (api.key.isNotEmpty) return;
    final da = await api.readPath(daPath);
    final take = da?['take'];
    if (da == null ||
        take == null ||
        (da['shipping']?['product_id'] == line['product_id'] &&
            (take['sending'] != null ||
                take['ask'] != null ||
                (take['ours'] is int &&
                    take['ours'] > take['reserved'] + take['correction'])))) {
      throw pending;
    }
    if (!ready()) throw changed;
    return;
  }
  if (units > issueLimit(line) || state['seen'] is! Json || !ready()) {
    throw changed;
  }
  final target = (line['ordered'] as int) + extra;
  Future<Json> sync() async {
    if (!ready()) throw changed;
    final da = await api.postPath('$daPath/read', {}, active: ready);
    final take = da?['take'];
    if (da?['mine'] != true ||
        da['request_id'] != order['drukarmy_request_id'] ||
        da['sync_held'] != false ||
        da['shipping']?['product_id'] != line['product_id'] ||
        da['shipping']?['why_not'] != null ||
        take is! Json ||
        take['take_id'] is! int ||
        take['read_at'] == null ||
        take['connected'] != true ||
        take['state'] != 'accepted' ||
        take['ask'] != null ||
        take['trouble'] != null ||
        take['no_answer'] == true ||
        !ready()) {
      throw pending;
    }
    return take;
  }

  Json? before;
  if (linked) {
    if (api.key.isNotEmpty) throw FarmError(tr.parcelLogin);
    before = await sync();
    if (before['sending'] != null ||
        before['ours'] != before['reserved'] + before['correction'] ||
        before['shipped'] >= before['reserved']) {
      throw pending;
    }
    if (!eq.equals(order, await api.readPath(path)) ||
        !eq.equals(state, await api.readPath('$path/fulfilment')) ||
        !ready()) {
      throw changed;
    }
  }
  try {
    final edited = await api.setOrderQuantity(
      order['id'],
      line['line_id'],
      target,
      ready,
    );
    if (edited['id'] != order['id'] ||
        edited['status'] != 'active' ||
        edited['drukarmy_request_id'] != order['drukarmy_request_id'] ||
        edited['customer_id'] != order['customer_id'] ||
        !ready()) {
      throw changed;
    }
    if (before != null) {
      final reserved = before['reserved'] + extra;
      bool matches(Json take) =>
          take['take_id'] == before!['take_id'] &&
          take['correction'] == before['correction'] &&
          take['shipped'] == before['shipped'] &&
          take['ours'] == before['ours'] + extra;
      var take = await sync();
      if (!matches(take)) throw pending;
      if (take['sending'] == reserved &&
          take['reserved'] == before['reserved']) {
        // BamDude debounces edits for 60 seconds. Only re-read, never re-PATCH.
        for (var seconds = 61; seconds > 0; seconds--) {
          countdown.value = seconds;
          await Future<void>.delayed(const Duration(seconds: 1));
          if (!ready()) throw changed;
        }
        countdown.value = 0;
        take = await sync();
      }
      if (!matches(take) ||
          take['reserved'] != reserved ||
          take['sending'] != null ||
          take['read_at'] == before['read_at']) {
        throw pending;
      }
    }
    if (!ready() || !eq.equals(edited, await api.readPath(path))) throw changed;
    final latest = await api.readPath('$path/fulfilment') as Json;
    final row = asRows(latest['lines'])
        .singleWhere((r) => r['line_id'] == line['line_id']);
    if (!ready() ||
        row['ordered'] != target ||
        inPlan(row) < units ||
        !eq.equals({
          ...line,
          'ordered': target,
          'can_receive': line['can_receive'] + extra,
          'over': row['over'],
        }, row) ||
        !eq.equals(latest['seen'], state['seen']) ||
        !eq.equals(latest['recipient'], state['recipient']) ||
        latest['customer_id'] != state['customer_id'] ||
        latest['closes_to_stock'] != false) {
      throw changed;
    }
  } catch (e) {
    if (countdown.value < 0) throw FarmError(tr.issueCheckPlan, 409);
    throw FarmError('${tr.issueCheckPlan} ${explain(e)}', 409);
  }
}

Json issueLine(Json line, Json? part, int units) {
  final item = part ?? line;
  RangeError.checkValueInInterval(units, 1, issueLimit(item), 'units');
  final receive = _toReceive(item, units);
  final quantities = <String, dynamic>{
    if (receive > 0) 'receive': receive,
    'issue': units,
  };
  return {
    'line_id': line['line_id'],
    if (part == null)
      ...quantities
    else
      'parts': [
        {'part_id': part['part_id'], ...quantities},
      ],
  };
}

Json documentsSeen(Json seen) => {
  'issue_id': seen['issue_id'],
  'write_off_id': seen['write_off_id'],
};

String _boxSize(Json box) => tr.parcelBoxSize(
  "${box['length_mm']} × ${box['width_mm']} × ${box['height_mm']}",
);

Widget _choice<T extends Object>(
  String label,
  T? current,
  Map<T, String> options,
  ValueChanged<T> change,
) => DropdownButtonFormField<T>(
  key: ValueKey((label, current)),
  isExpanded: true,
  initialValue: options.containsKey(current) ? current : null,
  decoration: InputDecoration(labelText: label),
  items: [
    for (final e in options.entries)
      DropdownMenuItem(
        value: e.key,
        child: Text(e.value, overflow: TextOverflow.ellipsis),
      ),
  ],
  onChanged: (v) {
    if (v != null) change(v);
  },
);

Widget _input(
  String label,
  String initial,
  ValueChanged<String> update, {
  bool digits = false,
  int? max,
  Key? key,
}) => TextFormField(
  key: key,
  initialValue: initial,
  maxLength: max,
  keyboardType: digits ? TextInputType.number : TextInputType.text,
  decoration: InputDecoration(labelText: label),
  onChanged: update,
);

Widget _block(String title, List<Widget> contents) => Card(
  child: Padding(
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        ),
        ...contents,
      ],
    ),
  ),
);

class Shipment extends StatefulWidget {
  const Shipment({
    super.key,
    required this.api,
    required this.fresh,
    required this.order,
    required this.state,
    required this.line,
    this.part,
  });
  final BamDude api;
  final ValueListenable<bool> fresh;
  final Json order, state, line;
  final Json? part;
  @override
  State<Shipment> createState() => _ShipmentState();
}

class _ShipmentState extends State<Shipment> {
  BamDude get api => widget.api;
  String get orderId => widget.order['id'].toString();
  Json get item => widget.part ?? widget.line;
  late final int available = issueLimit(item);
  bool get validUnits => units > 0 && units <= available;
  late final String? session = api.sessionId;
  bool ready() =>
      mounted &&
      widget.fresh.value &&
      session == api.sessionId &&
      api.key.isEmpty;
  int units = 0;
  final groups = <Json>[];
  List<Json> boxes = [], origins = [], profiles = [];
  String? origin, profile, keyResult;
  bool configured = false;

  Future<void> checkKey() => work(() async {
    keyResult = null;
    final result = await api.postPath('$_np/key/check', {}, active: ready);
    if (!ready()) throw changed;
    final n = result['senders'];
    keyResult = switch (result['status']) {
      'ok' when n is int => _join([
        tr.parcelKeyOk,
        '$n${result['at_least'] == true ? '+' : ''}',
      ]),
      'denied' || 'refused' => tr.parcelKeyDenied,
      'missing' || 'unreadable' => tr.parcelSetup,
      _ => tr.parcelKeyUnavailable,
    };
  });
  Json? da, estimate;
  final selected = <int>{};
  final targets = <String, Json>{};
  String number = '', description = '';
  bool report = false,
      create = false,
      enabled = false,
      busy = false,
      loaded = false;
  String? error;
  int get places => groups.fold(0, (n, g) => n + (g['count'] as int));
  bool get packed =>
      groups.isNotEmpty &&
      places <= 1000 &&
      groups.every(
        (g) =>
            (g['name'] as String).trim().isNotEmpty &&
            g['count'] > 0 &&
            g['gross_g'] > g['tare_g'] &&
            g['gross_g'] <= 10000000 &&
            g['tare_g'] >= 0 &&
            g['tare_g'] <= 100000 &&
            [
              'length_mm',
              'width_mm',
              'height_mm',
            ].every((k) => g[k] > 0 && g[k] <= 10000),
      );
  bool get canQuote =>
      packed && validUnits && origin != null && targets['branches'] != null;
  bool get valid =>
      packed &&
      validUnits &&
      (!report || selected.isNotEmpty) &&
      (create
          ? (enabled &&
                canQuote &&
                targets['contacts'] != null &&
                description.trim().length >= 2 &&
                estimate?['cost_uah'] != null &&
                (estimate!['issues'] as List).isEmpty)
          : _number.hasMatch(number));
  Json get route => {
    'origin': origin,
    'city': targets['cities']?['ref'],
    'branch': targets['branches']?['ref'],
    'units': units,
    'packing': {'groups': groups},
  };

  @override
  void initState() {
    super.initState();
    units = inPlan(item);
    load();
  }

  Future<void> load() async {
    try {
      if (!ready()) throw changed;
      final settings = await api.readPath('$_np/origins') as Json;
      boxes = asRows(await api.readPath('stock-issues/packing/boxes'));
      if (groups.isEmpty && boxes.isNotEmpty) {
        groups.add({...boxes.first, 'count': 1, 'gross_g': 0, 'units': null});
      }
      configured = settings['configured'] == true;
      if (configured) origins = asRows(settings['origins']);
      enabled = settings['creation_enabled'] == true;
      if (origins.isNotEmpty) origin = origins.first['name'];
      try {
        profiles = asRows((await api.readPath('$_np/profiles'))['profiles']);
        if (profiles.isNotEmpty) profile = profiles.first['name'];
      } on FarmError catch (e) {
        if (e.status != 404) rethrow;
      }
      if (widget.order['drukarmy_request_id'] != null) {
        da = await api.readPath('drukarmy/orders/$orderId') as Json?;
      }
      if (mounted) {
        setState(() {
          loaded = true;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = tr.parcelUnsupported);
    }
  }

  void change(VoidCallback fn) => setState(() {
    fn();
    estimate = null;
    error = null;
  });
  Future<void> work(Future<void> Function() run) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (!ready()) throw changed;
      await run();
    } catch (e) {
      if (mounted) setState(() => error = explain(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addPhoto(ImageSource source) => work(() async {
    final file = await ImagePicker().pickImage(
      source: source,
      requestFullMetadata: false,
      maxWidth: 2400,
      maxHeight: 2400,
      imageQuality: 88,
    );
    if (file == null || !ready()) return;
    if (await file.length() > 20 * 1024 * 1024) {
      throw FarmError(tr.msgImageTooLarge);
    }
    final bytes = await file.readAsBytes();
    final photo = await api.dispatchPhoto(widget.order['id'], bytes, ready);
    if (!mounted) return;
    (da!['photos'] as List).add(photo);
    selected.add(photo['id']);
  });

  Future<void> quote() => work(() async {
    estimate = null;
    estimate = await api.postPath('$_np/quote', route, active: ready) as Json;
  });

  Future<void> lookup(
    String kind,
    String label, {
    String? parent,
    String? child,
  }) async {
    final entry = await showDialog<Json>(
      context: context,
      builder: (_) => _Directory(
        api: api,
        kind: kind,
        label: label,
        parent: targets[parent]?['ref'],
        active: ready,
      ),
    );
    if (entry != null && mounted) {
      change(() {
        targets[kind] = entry;
        if (child != null) targets.remove(child);
      });
    }
  }

  Widget pick(String kind, String label, {String? parent, String? child}) =>
      OutlinedButton(
        onPressed: parent != null && targets[parent] == null
            ? null
            : () => lookup(kind, label, parent: parent, child: child),
        child: Text(_join([label, targets[kind]?['name']])),
      );

  Future<void> submit() async {
    if (!valid || busy) return;
    final recipient = widget.state['recipient'] as Json;
    final seen = widget.state['seen'] as Json;
    final operation = _uuid.v4();
    final Json body = {
      'lines': [issueLine(widget.line, widget.part, units)],
      'complete': false,
      'recipient': recipient,
      'seen': documentsSeen(seen),
      'packing': {'groups': groups},
      if (report) 'report': {'method': 'np', 'photos': selected.toList()},
      if (create)
        'create_waybill': {
          'operation': operation,
          'route': route,
          'expected_uah': estimate!['cost_uah'],
          'description': description.trim(),
          'recipient': targets['recipients']!['ref'],
          'contact': targets['contacts']!['ref'],
        }
      else
        'waybill': number,
    };
    final summary = [
      _join([
        widget.order['code'],
        widget.line['product_name'],
        widget.part?['name'],
      ]),
      _join([
        recipient['name'],
        recipient['phone'],
        recipient['delivery_details'],
      ]),
      '${tr.parcelQuantity} $units / $available',
      issueBreakdown(widget.order, item, units),
      '${tr.parcelPlaces} $places',
      for (final g in groups)
        "${g['name']} · ${_boxSize(g)} · ${g['count']} × ${g['gross_g']} g",
      if (create) ...[
        tr.parcelCreate,
        _join([origin, for (final v in targets.values) v['name']]),
        description,
        price,
      ] else
        number,
      if (report)
        '${tr.parcelReport} · ${selected.length} 📷'
      else
        tr.parcelNone,
    ].join('\n');
    int? issued;
    bool attempted = false, uncertain = false;
    final countdown = ValueNotifier(0);
    setState(() => busy = true);
    await perform(context, tr.parcelSend, summary, (active) async {
      if (attempted) throw changed;
      bool current() => ready() && active();
      final path = 'projects/$orderId';
      const eq = DeepCollectionEquality();
      if (!current() ||
          !eq.equals(widget.order, await api.readPath(path)) ||
          !eq.equals(widget.state, await api.readPath('$path/fulfilment')) ||
          !current()) {
        throw changed;
      }
      attempted = true;
      if (widget.part == null) {
        await prepareIssue(
          api,
          widget.order,
          widget.state,
          widget.line,
          units,
          current,
          countdown,
        );
      }
      try {
        final result = await api.postPath(
          '$path/fulfilment',
          body,
          active: current,
        ) as Json;
        issued = result['issue_id'] as int;
        return tr.msgIssuedDispatchNote(result['issue_code'].toString());
      } catch (e) {
        if (e is FarmError && (e.status ?? 500) < 500) rethrow;
        uncertain = true;
        if (create && current()) {
          try {
            issued =
                (await api.readPath('$_np/operations/$operation'))?['issue_id']
                    as int?;
          } catch (_) {}
        }
        return tr.parcelCheck;
      }
    }, countdown: countdown);
    if (!mounted) return;
    if (issued != null || uncertain) {
      Navigator.pushReplacement<void, void>(
        context,
        MaterialPageRoute(
          builder: (_) => Dispatches(
            api: widget.api,
            fresh: widget.fresh,
            order: widget.order,
            issue: issued,
            profile: profile,
            uncertain: uncertain,
          ),
        ),
      );
    } else {
      setState(() {
        busy = false;
        if (attempted) estimate = null;
      });
    }
  }

  String get price {
    final q = estimate!;
    return "${tr.parcelEstimate} ${q['cost_uah'] ?? '—'} ₴ · ${q['payer'] == 'Sender' ? tr.parcelSender : tr.parcelRecipient}\n${tr.parcelValue} ${q['declared_uah']} ₴\n${(q['issues'] as List).join(', ')}";
  }

  Widget group(Json g) {
    final index = groups.indexOf(g);
    // Several carrier presets share a name but have different folding heights.
    final preset = g.containsKey('remember')
        ? -1
        : boxes.indexWhere((b) => b.entries.every((e) => g[e.key] == e.value));
    Widget field(String k, String label) => _input(
      label,
      g[k] == 0 ? '' : g[k].toString(),
      (v) => change(() => g[k] = int.tryParse(v) ?? -1),
      digits: true,
      key: ValueKey((k, preset)),
    );
    return KeyedSubtree(
      key: ObjectKey(g),
      child: _block('${tr.parcelGroup} · ${index + 1}', [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                key: ValueKey(preset),
                initialValue: preset,
                isExpanded: true,
                isDense: false,
                itemHeight: null,
                decoration: InputDecoration(labelText: tr.parcelBox),
                items: [
                  DropdownMenuItem(value: -1, child: Text(tr.parcelOwn)),
                  for (final (i, b) in boxes.indexed)
                    DropdownMenuItem(
                      value: i,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              b['name'],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              _boxSize(b),
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
                onChanged: (i) {
                  if (i == null) return;
                  change(() {
                    if (i < 0) {
                      g['name'] = '';
                      g['remember'] = false;
                    } else {
                      g.remove('remember');
                      g.addAll(boxes[i]);
                    }
                  });
                },
              ),
            ),
            IconButton(
              onPressed: () => change(() => groups.remove(g)),
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
        if (preset < 0) ...[
          _input(
            tr.parcelName,
            g['name'],
            (v) => change(() => g['name'] = v),
            max: 80,
          ),
          Text(tr.parcelDimensions),
          Row(
            children: [
              for (final (k, t) in const {
                'length_mm': 'L',
                'width_mm': 'W',
                'height_mm': 'H',
              }.entries.map((e) => (e.key, e.value)))
                Expanded(child: field(k, t)),
            ],
          ),
          field('tare_g', tr.parcelTare),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: g['remember'] == true,
            title: Text(tr.parcelRemember),
            onChanged: (v) => change(() => g['remember'] = v == true),
          ),
        ],
        Row(
          children: [
            Expanded(child: field('count', tr.parcelCount)),
            const SizedBox(width: 14),
            Expanded(flex: 2, child: field('gross_g', tr.parcelGross)),
          ],
        ),
      ]),
    );
  }

  void addGroup() => change(
    () => groups.add({
      'name': '',
      'tare_g': 0,
      'length_mm': 0,
      'width_mm': 0,
      'height_mm': 0,
      'count': 1,
      'gross_g': 0,
      'units': null,
      'remember': false,
    }),
  );

  @override
  Widget build(BuildContext context) {
    final shipping = da?['shipping'];
    final canReport =
        shipping != null &&
        shipping['why_not'] == null &&
        shipping['product_id'] == widget.line['product_id'] &&
        shipping['product_id'] != null &&
        widget.part == null;
    final recipient = widget.state['recipient'];
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text(tr.parcelTitle)),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy && ModalRoute.isCurrentOf(context) == true)
                  const LinearProgressIndicator(),
                if (error != null)
                  Text(error!, maxLines: 3, overflow: TextOverflow.ellipsis),
                ValueListenableBuilder(
                  valueListenable: widget.fresh,
                  builder: (_, fresh, child) => FilledButton.icon(
                    onPressed: fresh && valid && !busy ? submit : null,
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: Text(
                      '${tr.parcelConfirm} · $units / $available · 📦 $places',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        body: !loaded
            ? Center(
                child: error == null
                    ? const CircularProgressIndicator()
                    : TextButton(
                        onPressed: load,
                        child: Text(tr.parcelRefresh),
                      ),
              )
            : AbsorbPointer(
                absorbing: busy,
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    _block(
                      _join([
                        widget.order['code'],
                        widget.line['product_name'],
                        widget.part?['name'],
                      ]),
                      [
                        Text(
                          _join([
                            recipient['name'],
                            recipient['phone'],
                            recipient['delivery_details'],
                          ]),
                        ),
                        _input(
                          '${tr.parcelQuantity} / $available',
                          '$units',
                          (s) => change(
                            () => units = int.tryParse(s, radix: 10) ?? 0,
                          ),
                          digits: true,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          validUnits
                              ? issueBreakdown(widget.order, item, units)
                              : tr.msgEnterAValueFromTo('1', '$available'),
                          style: validUnits
                              ? null
                              : TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                        ),
                      ],
                    ),
                    for (final g in groups) group(g),
                    OutlinedButton.icon(
                      onPressed: groups.length >= 100 ? null : addGroup,
                      icon: const Icon(Icons.add_box_outlined),
                      label: Text(groups.isEmpty ? tr.parcelBox : tr.parcelAdd),
                    ),
                    _block(tr.parcelNp, [
                      if (origins.isEmpty) Text(tr.parcelSetup),
                      if (configured) ...[
                        OutlinedButton.icon(
                          onPressed: ready() && !busy ? checkKey : null,
                          icon: const Icon(Icons.vpn_key_outlined),
                          label: Text(tr.parcelCheckKey),
                        ),
                        if (keyResult != null) Text(keyResult!),
                      ],
                      if (!enabled) Text(tr.parcelOff),
                      if (enabled && origins.isNotEmpty)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: create,
                          title: Text(tr.parcelCreate),
                          onChanged: (v) => change(() => create = v),
                        ),
                      if (!create)
                        _input(
                          tr.parcelManual,
                          number,
                          (s) => setState(() => number = s.trim()),
                          digits: true,
                          max: 14,
                        ),
                      if (origins.isNotEmpty)
                        ExpansionTile(
                          key: ValueKey(create),
                          initiallyExpanded: create,
                          title: Text(tr.parcelQuote),
                          tilePadding: EdgeInsets.zero,
                          children: [
                            _choice<String>(tr.parcelOrigin, origin, {
                              for (final o in origins)
                                o['name'] as String: o['name'] as String,
                            }, (v) => change(() => origin = v)),
                            pick('cities', tr.parcelCity, child: 'branches'),
                            pick('branches', tr.parcelBranch, parent: 'cities'),
                            if (create) ...[
                              pick(
                                'recipients',
                                tr.parcelRecipient,
                                child: 'contacts',
                              ),
                              pick(
                                'contacts',
                                tr.parcelContact,
                                parent: 'recipients',
                              ),
                              _input(
                                tr.parcelDescription,
                                description,
                                (s) => setState(() => description = s),
                                max: 100,
                              ),
                            ],
                            OutlinedButton(
                              onPressed: canQuote ? quote : null,
                              child: Text(tr.parcelQuote),
                            ),
                            if (estimate != null) Text(price),
                          ],
                        ),
                    ]),
                    if (widget.order['drukarmy_request_id'] != null)
                      _block('ДрукАрмія', [
                        if (!canReport)
                          Text(tr.parcelNoReport)
                        else
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: report,
                            title: Text(tr.parcelReport),
                            onChanged: (v) => setState(() => report = v),
                          ),
                        if (report) ...[
                          Text(tr.parcelPhotos),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final source in ImageSource.values)
                                OutlinedButton(
                                  onPressed: selected.length >= 10
                                      ? null
                                      : () => addPhoto(source),
                                  child: Text(
                                    source == ImageSource.camera
                                        ? tr.parcelCamera
                                        : tr.parcelLibrary,
                                  ),
                                ),
                            ],
                          ),
                          for (final photo in asRows(da!['photos']))
                            CheckboxListTile(
                              value: selected.contains(photo['id']),
                              secondary: _Photo(
                                key: ValueKey(photo['id']),
                                api: api,
                                id: photo['id'],
                              ),
                              title: Text('#${photo['id']}'),
                              onChanged: (v) => setState(() {
                                if (v != true) {
                                  selected.remove(photo['id']);
                                } else if (selected.length < 10) {
                                  selected.add(photo['id']);
                                }
                              }),
                            ),
                        ],
                      ]),
                    if (profiles.isNotEmpty) Text(tr.parcelProfileHint),
                    if (profiles.isNotEmpty)
                      _choice<String>(tr.parcelProfile, profile ?? '', {
                        '': tr.parcelNoPrint,
                        for (final p in profiles)
                          p['name'] as String: p['name'] as String,
                      }, (v) => setState(() => profile = v)),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Photo extends StatefulWidget {
  const _Photo({super.key, required this.api, required this.id});
  final BamDude api;
  final int id;
  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  late final Future<Uint8List> bytes = widget.api.dispatchThumbnail(widget.id);
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: bytes,
    builder: (_, snap) => snap.hasData
        ? Image.memory(snap.data!, width: 54, height: 50, fit: BoxFit.cover)
        : const Icon(Icons.photo_outlined),
  );
}

class _Directory extends StatefulWidget {
  const _Directory({
    required this.api,
    required this.kind,
    required this.label,
    this.parent,
    required this.active,
  });
  final String kind, label;
  final String? parent;
  final BamDude api;
  final Active active;
  @override
  State<_Directory> createState() => _DirectoryState();
}

class _DirectoryState extends State<_Directory> {
  String term = '';
  bool busy = false;
  String? error;
  List<Json> rows = [];
  int page = 1;
  Future<void> find(int n) async {
    if (busy) return;
    setState(() {
      busy = true;
      rows = [];
      error = null;
    });
    try {
      rows = asRows(
        await widget.api.postPath('$_np/directory', {
          'kind': widget.kind,
          'query': term.trim(),
          'parent': widget.parent,
          'page': n,
        }, active: () => mounted && widget.active()),
      );
      page = n;
      if (rows.isEmpty) error = tr.parcelNoMatches;
    } catch (e) {
      error = explain(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.label),
    content: SizedBox(
      width: 380,
      height: 350,
      child: Column(
        children: [
          TextField(
            enabled: !busy,
            maxLength: 100,
            onChanged: (v) => setState(() {
              term = v;
              rows = [];
              page = 1;
              error = null;
            }),
            decoration: InputDecoration(labelText: tr.parcelLookup),
          ),
          FilledButton(
            onPressed:
                busy ||
                    (['cities', 'recipients'].contains(widget.kind) &&
                        term.trim().length < 2)
                ? null
                : () => find(1),
            child: Text(tr.parcelLookup),
          ),
          if (busy && ModalRoute.isCurrentOf(context) == true)
            const LinearProgressIndicator(),
          if (error != null) Text(error!, maxLines: 2),
          Expanded(
            child: ListView(
              children: [
                for (final r in rows)
                  ListTile(
                    title: Text(r['name']),
                    onTap: () => Navigator.pop(context, r),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      if (page > 1)
        IconButton(
          onPressed: busy ? null : () => find(page - 1),
          icon: const Icon(Icons.chevron_left),
        ),
      if (rows.isNotEmpty)
        IconButton(
          onPressed: () => find(page + 1),
          icon: const Icon(Icons.chevron_right),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr.msgBack),
      ),
    ],
  );
}
