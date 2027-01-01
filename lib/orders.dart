import 'language.dart';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'actions.dart';
import 'labels.dart';
import 'shipping.dart';
import 'bamdude.dart';
import 'main.dart' show amber, dim, mint, panel;

class OrdersPage extends StatefulWidget {
  const OrdersPage({
    super.key,
    required this.api,
    required this.fresh,
    this.initialId,
  });
  final BamDude api;
  final ValueListenable<bool> fresh;
  final int? initialId;
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

List<String> get _tabs => [
  tr.msgItems,
  tr.msgInventory,
  tr.msgPrints,
  tr.msgHistory,
];
Map<String, String> get _statuses => {
  'active': tr.msgActive,
  'completed': tr.msgCompleted306,
  'cancelled': tr.msgCancelled,
};
const _head = TextStyle(fontSize: 18, fontWeight: FontWeight.w600);
const _quiet = TextStyle(color: dim);
String _join(List<Object?> pieces) =>
    pieces.nonNulls.where((s) => s != '').join(' · ');
String _date(dynamic raw) {
  if (raw == null) return '';
  final s = raw.toString();
  if (s.length <= 10) return s;
  final d = DateTime.tryParse(
    RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(s) ? s : '${s}Z',
  )?.toLocal();
  return d == null ? '' : d.toString().substring(0, 16);
}

Widget _card(List<Widget> children, {VoidCallback? tap}) => Card(
  color: panel,
  margin: const EdgeInsets.only(bottom: 10),
  child: InkWell(
    onTap: tap,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  ),
);

const _green = Color(0xff00ae42);
const _sky = Color(0xff0ea5e9);
const _slate = Color(0xff64748b);

Widget _dispatchBar(Json d) {
  final values = [d['issued'], d['available'], d['shortfall']];
  if (values.any((v) => v is! int || v < 0) ||
      d['ordered'] == 0 ||
      values.cast<int>().sum != d['ordered']) {
    return const SizedBox.shrink();
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: SizedBox(
      height: 10,
      child: Row(
        children: [
          for (final (i, count) in values.cast<int>().indexed)
            if (count > 0)
              Expanded(
                flex: count,
                child: ColoredBox(
                  color: const [_green, _sky, _slate][i],
                  child: const SizedBox.expand(),
                ),
              ),
        ],
      ),
    ),
  );
}

Widget _summary(Json order, {VoidCallback? tap}) {
  final Json f = order['figures'] ?? order;
  final Json? dispatch = f['dispatch'];
  final stage = switch (order['stage']) {
    'printing' => tr.msgPrinting225,
    'qc' => tr.msgInspection,
    'prep' => tr.msgPreparation,
    'done' => tr.msgDone,
    _ => order['status'] == 'cancelled' ? tr.msgCancelled311 : null,
  };
  return _card([
    Row(
      children: [
        Expanded(
          child: Text(
            _join([order['code'], order['external_id'], stage]),
            style: const TextStyle(color: mint),
          ),
        ),
        if (tap != null) const Icon(Icons.chevron_right, color: dim),
      ],
    ),
    Text(order['name'], style: _head),
    Text(
      _join([
        order['customer_name'] ??
            (order['customer_id'] == null
                ? tr.msgForStock
                : tr.msgCustomer((order['customer_id']).toString())),
        if (order['due_date'] != null)
          tr.msgDue((order['due_date'].split('T').first).toString()),
        order['responsible_name'],
      ]),
      style: _quiet,
    ),
    const SizedBox(height: 12),
    if ((f['ordered'] ?? 0) > 0)
      LinearProgressIndicator(
        minHeight: 8,
        borderRadius: BorderRadius.circular(4),
        color: _green,
        backgroundColor: const Color(0xff38434d),
        value:
            ((f['progress'] as num?)?.toDouble() ??
                    (f['covered_units'] as int) / (f['ordered'] as int))
                .clamp(0.0, 1.0),
      ),
    const SizedBox(height: 6),
    Text(
      tr.msgCoveredOfRemaining(
        (f['covered_units']).toString(),
        (f['ordered']).toString(),
        (f['remaining']).toString(),
      ),
    ),
    Text(
      tr.msgPrintingQueued(
        (f['prints_in_progress']).toString(),
        (f['prints_queued']).toString(),
      ),
      style: _quiet,
    ),
    if (dispatch != null) ...[
      const Divider(),
      Text(
        tr.msgIssuedOf(
          (dispatch['issued']).toString(),
          (dispatch['ordered']).toString(),
        ),
        style: const TextStyle(
          color: Color(0xff63de90),
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      _dispatchBar(dispatch),
      const SizedBox(height: 6),
      Text(
        tr.msgAvailableToIssueOf(
          (dispatch['available']).toString(),
          (dispatch['outstanding']).toString(),
        ),
        style: const TextStyle(color: Color(0xff70cdff)),
      ),
      Text(
        tr.msgShortByForDispatch((dispatch['shortfall']).toString()),
        style: _quiet,
      ),
      Text(tr.msgHeld((dispatch['held']).toString())),
    ] else
      Text(
        _join([
          if (f['held_units'] != null) tr.msgHeld((f['held_units']).toString()),
          tr.msgIssued((f['issued_units']).toString()),
        ]),
      ),
  ], tap: tap);
}

class _OrdersPageState extends State<OrdersPage> {
  int tab = 0, page = 1;
  String status = 'active', query = '';
  final search = TextEditingController();
  int? get id => widget.initialId;
  String get path => 'projects/$id';
  late Future<Json> data = load();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<Json> load() async {
    if (id == null) {
      final params = Uri(
        queryParameters: {
          'page': '$page',
          'per_page': '20',
          'status': status,
          if (query.isNotEmpty) 'q': query,
        },
      ).query;
      return await widget.api.readPath('projects/?$params') as Json;
    }
    final order = await widget.api.readPath(path) as Json;
    if (order['id'] != id) throw changed;
    final section = switch (tab) {
      1 => 'fulfilment',
      2 => 'archives?limit=30&offset=${(page - 1) * 30}',
      3 => 'timeline?limit=100',
      _ => null,
    };
    return {
      'order': order,
      if (section != null)
        'section': await widget.api.readPath('$path/$section'),
    };
  }

  void reload({int? next}) => setState(() {
    page = next ?? page;
    data = load();
  });

  Future<void> open(Json row) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OrdersPage(
          api: widget.api,
          fresh: widget.fresh,
          initialId: row['id'],
        ),
      ),
    );
    if (mounted) reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(id == null ? tr.msgOrders : tr.msgOrder((id).toString())),
      actions: [
        if (id != null)
          IconButton(
            tooltip: tr.msgOrderQRCode,
            icon: const Icon(Icons.qr_code),
            onPressed: () => showTag(
              context,
              widget.api.server,
              'projects',
              id!,
              tr.msgOrder((id).toString()),
            ),
          ),
        tool(tr.msgRefresh, Icons.refresh, reload),
      ],
    ),
    body: SafeArea(
      child: ValueListenableBuilder<bool>(
        valueListenable: widget.fresh,
        builder: (context, fresh, _) => Column(
          children: [
            if (!fresh)
              Text(tr.msgDisconnectedReadOnly, style: TextStyle(color: amber)),
            if (id == null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextField(
                  controller: search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => filter(),
                  decoration: InputDecoration(
                    hintText: tr.msgCodeCustomerOrName,
                    prefixIcon: tool(tr.msgSearch, Icons.search, filter),
                    suffixIcon: tool(tr.msgClear, Icons.clear, () {
                      search.clear();
                      filter();
                    }),
                  ),
                ),
              ),
            SizedBox(
              height: 58,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final item
                      in (id == null ? _statuses.values : _tabs).indexed)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        showCheckmark: false,
                        label: Text(item.$2),
                        selected: tab == item.$1,
                        onSelected: (_) {
                          tab = item.$1;
                          if (id == null) {
                            status = _statuses.keys.elementAt(tab);
                          }
                          reload(next: 1);
                        },
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<Json>(
                future: data,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return problem(snapshot.error!, reload);
                  }
                  final result = snapshot.requireData;
                  final Json? order = result['order'];
                  final section = result['section'];
                  final editable = fresh && order?['status'] == 'active';
                  final rows = id == null
                      ? asRows(result['items'])
                      : tab >= 2
                      ? asRows(section)
                      : <Json>[];
                  return RefreshIndicator(
                    onRefresh: () async {
                      reload();
                      try {
                        await data;
                      } catch (_) {
                        /* FutureBuilder shows the read failure. */
                      }
                    },
                    child: ListView(
                      key: ValueKey((id, tab, page, query)),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                      children: [
                        if (order == null) ...[
                          if (rows.isEmpty) Center(child: Text(tr.msgNoOrders)),
                          for (final row in rows)
                            _summary(row, tap: () => open(row)),
                          pager(page < result['meta']['last_page']),
                        ] else ...[
                          _summary(order),
                          if (tab == 0) ...production(order, editable),
                          if (tab == 1) ...stock(order, section, editable),
                          if (tab == 2) ...[
                            for (final row in rows)
                              archive(order, row, editable),
                            pager(rows.length == 30),
                          ],
                          if (tab == 3) ...[
                            Text(tr.msgLatestEventsUpTo100, style: _quiet),
                            for (final row in rows) _event(row),
                          ],
                          if (tab >= 2 && rows.isEmpty)
                            Center(child: Text(tr.msgNoEntries)),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
  void filter() {
    query = search.text.trim();
    reload(next: 1);
  }

  Widget pager(bool more) => page == 1 && !more
      ? const SizedBox.shrink()
      : Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            tool(
              tr.msgBack,
              Icons.chevron_left,
              page <= 1 ? null : () => reload(next: page - 1),
            ),
            Text(tr.msgPage((page).toString())),
            tool(
              tr.msgNext,
              Icons.chevron_right,
              more ? () => reload(next: page + 1) : null,
            ),
          ],
        );

  Iterable<Widget> production(Json order, bool editable) sync* {
    final Json f = order['figures'];
    yield _card([
      Text(
        tr.msgPrintedFromStockDefects(
          (f['printed']).toString(),
          (f['from_stock_units']).toString(),
          (f['defective']).toString(),
        ),
      ),
      if (order['notes'] != null) Text(order['notes'], style: _quiet),
    ]);
    for (final line in asRows(order['lines'])) {
      final parts = asRows(line['parts']);
      yield _card([
        Text(
          _join([
            line['product_name'],
            '#${line['id']}',
            line['material'],
            line['color'],
          ]),
          style: _head,
        ),
        if (line['mode'] == 'product')
          Text(
            tr.msgCoveredOf(
              (line['covered_units']).toString(),
              (line['quantity']).toString(),
            ),
          ),
        Text(
          tr.msgHeldIssued(
            (line['held']).toString(),
            (line['issued']).toString(),
          ),
        ),
        if (line['note'] != null) Text(line['note'], style: _quiet),
        for (final part in parts) ...[
          const Divider(),
          Text(
            tr.msgUsableRequired(
              (part['name']).toString(),
              (part['usable']).toString(),
              (part['need']).toString(),
            ),
          ),
          Text(
            tr.msgRemainingPrintingQueued(
              (part['remaining']).toString(),
              (part['in_progress']).toString(),
              (part['queued']).toString(),
            ),
            style: _quiet,
          ),
          if ((part['count_adjustment'] ?? 0) != 0)
            Text(
              tr.msgAdjustment((part['count_adjustment']).toString()),
              style: const TextStyle(color: amber),
            ),
        ],
        if (parts.isNotEmpty && order['status'] == 'active')
          OutlinedButton.icon(
            onPressed: editable ? () => recount(order, line) : null,
            icon: const Icon(Icons.inventory_2_outlined),
            label: Text(tr.msgRecountParts),
          ),
      ]);
    }
  }

  Future<void> shipment(
    Json order, [
    Json? state,
    Json? line,
    Json? part,
  ]) async {
    if (widget.api.key.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr.parcelLogin)));
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => state == null
            ? Dispatches(api: widget.api, fresh: widget.fresh, order: order)
            : Shipment(
                api: widget.api,
                fresh: widget.fresh,
                order: order,
                state: state,
                line: line!,
                part: part,
              ),
      ),
    );
    if (mounted) reload();
  }

  Iterable<Widget> stock(Json order, Json state, bool editable) sync* {
    if (state['seen'] is Json && state['closes_to_stock'] == false) {
      yield OutlinedButton.icon(
        onPressed: () => shipment(order),
        icon: const Icon(Icons.receipt_long_outlined),
        label: Text(tr.parcelHistory),
      );
    }
    final issue =
        state['closes_to_stock'] == false &&
        state['customer_id'] is int &&
        state['customer_id'] == order['customer_id'] &&
        state['recipient'] is Json;
    yield Text(
      _join([
        tr.msgReadyToReceive((state['can_receive']).toString()),
        tr.msgAssemble((state['can_assemble']).toString()),
        if (!issue) tr.msgIssueUnavailable,
      ]),
      style: _quiet,
    );
    for (final line in asRows(state['lines'])) {
      final pos = line['stock_position'];
      final title = _join([
        line['product_name'],
        '#${line['line_id']}',
        for (final c in asRows(line['configuration']?['choices'] ?? const []))
          '${c['group_name']} · ${c['option_name']}',
        pos?['code'],
        pos?['location'],
      ]);
      yield _card([
        Text(title, style: _head),
        if (line['mode'] == 'product')
          ...movement(order, state, line, null, title, editable, issue),
        for (final part in asRows(line['parts'])) ...[
          const Divider(),
          Text(
            _join([
              if (line['mode'] == 'product') tr.msgExtra,
              part['name'],
              '#${part['part_id']}',
            ]),
          ),
          ...movement(
            order,
            state,
            line,
            part,
            _join([title, part['name'], '#${part['part_id']}']),
            editable,
            issue,
          ),
        ],
      ]);
    }
  }

  Iterable<Widget> movement(
    Json order,
    Json state,
    Json line,
    Json? part,
    String title,
    bool editable,
    bool issue,
  ) sync* {
    final item = part ?? line;
    yield Text(
      tr.msgHeldIssuedOf(
        (item['held']).toString(),
        (item['issued']).toString(),
        (item['wanted'] ?? item['ordered']).toString(),
      ),
    );
    final available = issue ? issueLimit(item) : 0;
    final limits = <String, int>{
      if (issue) 'issue': available,
      if (part == null) 'assemble': line['can_assemble'],
      'receive': item['can_receive'],
    };
    yield Wrap(
      spacing: 8,
      children: [
        if (available > 0 && state['seen'] is Json)
          FilledButton.tonalIcon(
            onPressed: editable
                ? () => shipment(order, state, line, part)
                : null,
            icon: const Icon(Icons.local_shipping_outlined),
            label: Text(tr.parcelTitle),
          ),
        for (final e in limits.entries)
          if (e.value > 0)
            OutlinedButton(
              onPressed: !editable
                  ? null
                  : () async {
                      final issuing = e.key == 'issue';
                      final Json recipient = state['recipient'] ?? {};
                      final action = _moves[e.key]!;
                      final n = _Count(
                        action,
                        max: e.value.clamp(0, 1000000),
                        min: 1,
                      );
                      final who = _join([
                        order['customer_name'] ??
                            tr.msgCustomer((order['customer_id']).toString()),
                        recipient['name'],
                        recipient['phone'],
                        recipient['delivery_method'],
                        recipient['delivery_details'],
                      ]);
                      final info = issuing
                          ? tr.msgRecipientASeparateDispatchNoteWillBe(
                              (who).toString(),
                            )
                          : tr.msgConfirmOnlyTheQuantityYouPhysicallyChecked;
                      final entry = await ask(
                        action,
                        '$title\n$info',
                        [n],
                        waybill: issuing,
                        breakdownFor: issuing
                            ? (units) => issueBreakdown(order, item, units)
                            : null,
                      );
                      if (entry == null || !mounted) return;
                      final Json body = {
                        'lines': [
                          if (issuing)
                            issueLine(line, part, n.actual)
                          else
                            {
                              'line_id': line['line_id'],
                              if (part == null)
                                e.key: n.actual
                              else
                                'parts': [
                                  {'part_id': part['part_id'], e.key: n.actual},
                                ],
                            },
                        ],
                        if (issuing) 'recipient': recipient,
                        if (issuing && state['seen'] is Json)
                          'seen': documentsSeen(state['seen']),
                        if (entry.isNotEmpty) 'waybill': entry,
                        'complete': false,
                      };
                      await save(
                        order,
                        '$path/fulfilment',
                        state,
                        body,
                        action,
                        tr.msgPcs347(
                          (title).toString(),
                          (action).toString(),
                          (n.actual).toString(),
                          issuing
                              ? '${issueBreakdown(order, item, n.actual)}\n$info'
                              : info,
                          (entry.isEmpty
                                  ? ''
                                  : tr.msgWaybill((entry).toString()))
                              .toString(),
                        ),
                        issueProduct: issuing && part == null ? line : null,
                      );
                    },
              child: Text(
                tr.msgUpTo((_moves[e.key]).toString(), (e.value).toString()),
              ),
            ),
      ],
    );
  }

  Widget archive(Json order, Json a, bool editable) {
    final name = _join(['#${a['id']}', a['print_name'] ?? a['filename']]);
    final completed = a['status'] == 'completed';
    return _card([
      Text(name, style: _head),
      Text(
        _join([
          a['printer_name'],
          _date(a['completed_at'] ?? a['started_at'] ?? a['created_at']),
        ]),
        style: _quiet,
      ),
      Text(
        _join([
          _printStates[a['status']] ?? a['status'],
          tr.msgPcs349((a['quantity']).toString()),
          if (completed) tr.msgDefects((a['defective_count']).toString()),
        ]),
      ),
      if (completed && a['quantity'] > 0 && order['status'] == 'active')
        OutlinedButton(
          onPressed: editable ? () => defects(order, a, name) : null,
          child: Text(tr.msgEditDefects),
        ),
    ]);
  }

  bool opening = false;
  Future<Json?> readForEdit(String url, {Json? order}) async {
    if (opening || !widget.fresh.value) return null;
    opening = true;
    final before = data;
    try {
      if (order != null) {
        final latest = await widget.api.readPath(path);
        if (!mounted ||
            before != data ||
            !widget.fresh.value ||
            !ModalRoute.of(context)!.isCurrent) {
          return null;
        }
        if (!const DeepCollectionEquality().equals(order, latest)) {
          notice(changed.message);
          reload();
          return null;
        }
      }
      final snapshot = await widget.api.readPath(url) as Json;
      if (mounted &&
          ModalRoute.of(context)!.isCurrent &&
          before == data &&
          widget.fresh.value) {
        return snapshot;
      }
    } catch (e) {
      if (mounted) notice(explain(e));
    } finally {
      opening = false;
    }
    return null;
  }

  void notice(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> defects(Json order, Json a, String name) async {
    final url = '$path/archives/${a['id']}';
    final state = await readForEdit('$url/parts');
    if (state == null || !mounted) return;
    if (state['archive_id'] != a['id'] ||
        state['defective_count'] != a['defective_count'] ||
        state['quantity'] != a['quantity']) {
      notice(changed.message);
      reload();
      return;
    }
    final parts = asRows(state['parts']);
    final fields = [
      if (parts.isEmpty)
        _Count(
          tr.msgDefects351,
          max: state['quantity'],
          before: state['defective_count'],
        ),
      for (final p in parts)
        _Count(
          '${p['name']} #${p['id']}',
          max: p['quantity'],
          before: p['defective'],
        ),
    ];
    final entry = await ask(
      tr.msgEditDefects,
      tr.msgEnterTheTotalDefectsForThisPrint((name).toString()),
      fields,
    );
    if (entry == null || !mounted) return;
    await save(
      order,
      '$url/parts',
      state,
      {
        if (parts.isEmpty)
          'defective_count': fields.single.actual
        else
          'parts': [
            for (final (i, p) in parts.indexed)
              {'id': p['id'], 'defective': fields[i].actual},
          ],
      },
      tr.msgEditDefects,
      '$name\n${changes(fields)}',
      writePath: '$url/defects',
    );
  }

  Future<void> recount(Json order, Json line) async {
    final url = '$path/lines/${line['id']}/recount';
    final state = await readForEdit(url, order: order);
    if (state == null || !mounted) return;
    final parts = asRows(state['parts']);
    if (state['blocked'] != null ||
        parts.isEmpty ||
        state['token'] is! String ||
        (state['token'] as String).length != 64) {
      notice(switch (state['blocked']) {
        'order_recount_shared' => tr.msgSharedPrintAcrossMultipleLinesCheckThe,
        'order_recount_received' => tr.msgCheckItemsAlreadyReceivedInInventory,
        _ => tr.msgRecountUnavailableRefreshTheOrder,
      });
      return;
    }
    final title = '${line['product_name']} #${line['id']}';
    final Json? box = state['box'];
    final int? reserved = box?['reserved'];
    final exclusion = reserved == null
        ? tr.msgExcludePartsReservedFromFreeStockThe
        : reserved > 0
        ? tr.msgExcludePartsReservedFromFreeStock((reserved).toString())
        : '';
    bool? whole = false;
    if (box != null && parts.length == 1) {
      whole = await showDialog<bool>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(title),
          children: [
            if (exclusion.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Text(exclusion, style: const TextStyle(color: amber)),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                tr.msgWholeBoxPcsIncludesHeld(
                  (box['book']).toString(),
                  (box['held']).toString(),
                ),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                tr.msgUnreceivedOnlyPcs((parts.single['book']).toString()),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr.msgCancel),
            ),
          ],
        ),
      );
    }
    if (whole == null || !mounted) return;
    final action = whole ? tr.msgWholeBox : tr.msgUnreceivedOnly;
    final int held = whole ? box!['held'] : 0;
    final fields = [
      for (final p in parts)
        _Count(
          '${p['name']} #${p['part_id']}',
          min: held,
          before: whole ? box!['book'] : p['book'],
          hint: whole
              ? tr.msgHeld((held).toString())
              : tr.msgExcludedFromCount((p['protected']).toString()),
        ),
    ];
    final info = whole
        ? tr.msgIncludeHeldPiecesIfAnyAreMissing((held).toString())
        : tr.msgExcludeHeldAndReceivedItemsExcessStock;
    final reason = await ask(
      action,
      [title, info, if (whole && exclusion.isNotEmpty) exclusion].join('\n'),
      fields,
      reason: true,
    );
    if (reason == null || !mounted) return;
    await save(
      order,
      url,
      state,
      {
        'expected_token': state['token'],
        'whole_box': whole,
        'reason': reason,
        'parts': [
          for (final (i, p) in parts.indexed)
            if (fields[i].modified)
              {'part_id': p['part_id'], 'actual': fields[i].actual},
        ],
      },
      action,
      [
        title,
        changes(fields),
        if (whole)
          tr.msgHeldUnreceivedAfterRecount(
            (held).toString(),
            (fields.single.actual - held).toString(),
          ),
        if (whole && exclusion.isNotEmpty) exclusion,
        reason,
        tr.msgThePrintQueueWillStayUnchanged,
      ].join('\n'),
    );
  }

  String changes(List<_Count> fields) => fields
      .where((f) => f.modified)
      .map((f) => '${f.label} · ${f.before} → ${f.actual}')
      .join('\n');

  Future<String?> ask(
    String title,
    String summary,
    List<_Count> fields, {
    bool reason = false,
    bool waybill = false,
    String Function(int)? breakdownFor,
  }) {
    final form = GlobalKey<FormState>();
    String extra = '';
    String? error;
    String? breakdown;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(summary),
                for (final f in fields) ...[
                  const SizedBox(height: 12),
                  Text(
                    _join([
                      f.label,
                      if (f.before != null)
                        tr.msgCurrently((f.before).toString()),
                      f.hint,
                    ]),
                  ),
                  TextFormField(
                    initialValue: reason ? null : f.before?.toString(),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      hintText: reason
                          ? tr.msgActualCount
                          : '${f.min}–${f.max}',
                    ),
                    validator: (v) {
                      final n = int.tryParse(v?.trim() ?? '', radix: 10);
                      if (n == null || n < f.min || n > f.max) {
                        return tr.msgEnterAValueFromTo(
                          (f.min).toString(),
                          (f.max).toString(),
                        );
                      }
                      return null;
                    },
                    onSaved: (v) => f.actual = int.parse(v!.trim(), radix: 10),
                    onChanged: breakdownFor == null
                        ? null
                        : (v) {
                            final units = int.tryParse(v.trim(), radix: 10);
                            update(
                              () => breakdown =
                                  units != null &&
                                      units >= f.min &&
                                      units <= f.max
                                  ? breakdownFor(units)
                                  : null,
                            );
                          },
                  ),
                  if (breakdown != null) Text(breakdown!),
                ],
                if (reason || waybill)
                  TextFormField(
                    maxLength: reason ? 1000 : 24,
                    decoration: InputDecoration(
                      labelText: reason ? tr.msgReason : tr.msgWaybillOptional,
                    ),
                    validator: (v) => reason && (v ?? '').trim().isEmpty
                        ? tr.msgEnterAReason
                        : null,
                    onSaved: (v) => extra = v!.trim(),
                  ),
                if (error != null)
                  Text(error!, style: const TextStyle(color: amber)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr.msgCancel),
            ),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                form.currentState!.save();
                if (!fields.any((f) => f.modified)) {
                  update(() => error = tr.msgQuantityUnchanged);
                  return;
                }
                Navigator.pop(ctx, extra);
              },
              child: Text(tr.msgReview),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> save(
    Json order,
    String url,
    Json snapshot,
    Json body,
    String action,
    String summary, {
    String? writePath,
    Json? issueProduct,
  }) async {
    final before = data;
    var attempted = false;
    final countdown = ValueNotifier(0);
    final sent = await perform(
      context,
      action,
      '${order['code']} · ${order['name']}\n$summary',
      (active) async {
        if (attempted) {
          throw changed;
        }
        attempted = true;
        bool ready() => active() && widget.fresh.value && data == before;
        const eq = DeepCollectionEquality();
        if (!ready() ||
            !eq.equals(order, await widget.api.readPath(path)) ||
            !ready() ||
            !eq.equals(snapshot, await widget.api.readPath(url)) ||
            !ready()) {
          throw changed;
        }
        if (issueProduct != null) {
          await prepareIssue(
            widget.api,
            order,
            snapshot,
            issueProduct,
            body['lines'].single['issue'],
            ready,
            countdown,
          );
        }
        try {
          final result = await widget.api.postPath(
            writePath ?? url,
            body,
            active: ready,
          ) as Json;
          if (result['issue_code'] != null) {
            return tr.msgIssuedDispatchNote((result['issue_code']).toString());
          }
          final used = result['already_used'];
          if (writePath?.endsWith('/defects') == true &&
              used is int &&
              used > 0) {
            return tr.msgChangesSaved +
                tr.msgDefectsAlreadyUsed(used.toString());
          }
          return tr.msgChangesSaved;
        } catch (e) {
          if (e is FarmError && e.status != null && e.status! < 500) rethrow;
          return tr.msgOutcomeUnknownCheckHistoryBeforeRetrying;
        }
      },
      onFailure: (_) {
        if (mounted) reload();
      },
      countdown: countdown,
    );
    if (sent && mounted) reload();
  }
}

class _Count {
  _Count(
    this.label, {
    this.min = 0,
    this.max = 1000000,
    this.before,
    this.hint,
  });
  final String label;
  final String? hint;
  final int min, max;
  final int? before;
  late int actual;
  bool get modified => actual != before;
}

Map<String, String> get _moves => {
  'assemble': tr.msgAssemble379,
  'receive': tr.msgReceive,
  'issue': tr.msgIssue,
};
Map<String, String> get _printStates => {
  'printing': tr.msgPrinting382,
  'completed': tr.msgCompleted,
  'failed': tr.msgError,
  'aborted': tr.msgAborted,
  'cancelled': tr.msgCancelled311,
  'stopped': tr.msgStopped,
};
Widget _event(Json row) {
  final Json m = row['metadata'] ?? {};
  return _card([
    Text(_join([_date(row['timestamp']), m['user_name']]), style: _quiet),
    Text(_events[row['event_type']] ?? row['title'], style: _head),
    Text(
      _join([
        row['description'],
        if (m['archive_id'] != null) tr.msgPrint((m['archive_id']).toString()),
        if (m['defective'] != null)
          tr.msgDefectsPcs((m['defective']).toString()),
        m['failure_reason'],
        m['product'],
        m['issue_code'],
        if (m['issue_code'] == null && m['issue_id'] != null)
          tr.msgDispatchNote((m['issue_id']).toString()),
        if (m['waybill'] != null) tr.msgWaybill389((m['waybill']).toString()),
        if (m['units'] != null) tr.msgPcs349((m['units']).toString()),
        m['note'],
      ]),
    ),
    for (final p in (m['parts'] is List ? m['parts'] : const []))
      if (p is Json && p['before'] != null)
        Text(
          '${p['name']} · ${p['before']} → ${p['after']}${p['box_before'] == null ? '' : tr.msgBox((p['box_before']).toString(), (p['box_after']).toString())}',
        )
      else if (p is List && p.length == 2)
        Text(_join(p.cast<Object?>())),
  ]);
}

Map<String, String> get _events => {
  'print_started': tr.msgPrintStarted,
  'print_completed': tr.msgPrintFinished,
  'print_failed': tr.msgPrintError,
  'print_cancelled': tr.msgPrintCancelled,
  'queued': tr.msgAddedToQueue,
  'auto_queued': tr.msgAddedToAutoQueue,
  'project_created': tr.msgOrderCreated,
  'parts_recounted': tr.msgPartsRecounted,
  'order_created': tr.msgOrderCreated,
  'status_changed': tr.msgStatusChanged,
  'fields_changed': tr.msgDetailsChanged,
  'responsible_changed': tr.msgAssigneeChanged,
  'stage_changed': tr.msgStageChanged,
  'line_added': tr.msgItemAdded,
  'line_changed': tr.msgItemUpdated,
  'line_removed': tr.msgItemRemoved,
  'line_configured': tr.msgItemComponentsChanged,
  'prints_filed': tr.msgPrintsAdded,
  'prints_unfiled': tr.msgPrintsUnlinked,
  'prints_relined': tr.msgPrintsMoved,
  'print_trashed': tr.msgPrintInTrash,
  'print_restored': tr.msgPrintRestored,
  'defects_recorded': tr.msgDefectsRecorded,
  'queue_items_filed': tr.msgJobAdded,
  'queue_items_unfiled': tr.msgJobMoved,
  'plan_enqueued': tr.msgPlanQueued,
  'plan_submission_cancelled': tr.msgPlanSubmissionCancelled,
  'line_rebalanced': tr.msgItemBalanced,
  'surplus_banked': tr.msgExcessInStock,
  'procurement_updated': tr.msgPurchaseChanged,
  'kits_assembled': tr.msgKitsAssembled,
  'goods_received': tr.msgReceivedIntoStock,
  'goods_issued': tr.msgIssuedToCustomer,
  'stock_taken': tr.msgReservedFromStock,
  'goods_written_off': tr.msgWrittenOff,
  'goods_stocked': tr.msgInFreeStock,
  'attachment_added': tr.msgAttachmentAdded,
  'attachment_removed': tr.msgAttachmentRemoved,
  'cover_changed': tr.msgCoverChanged,
  'version_migrated': tr.msgFileVersionChanged,
};
