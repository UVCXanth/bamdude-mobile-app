part of 'shipping.dart';

bool parcelQueueReady(Json d, DateTime now) {
  final value = d['last_seen_at'];
  if (value is! String) return false;
  final stamp = DateTime.tryParse(
    RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(value) ? value : '${value}Z',
  );
  if (stamp == null) return false;
  final age = now.difference(stamp).inSeconds;
  return age >= -15 &&
      age <= 120 &&
      d['enabled'] == true &&
      d['driver'] == 'windows-queue' &&
      d['transport'] == 'windows' &&
      d['protocol_version'] == 2 &&
      d['printer_reachable'] == true &&
      d['paper_state'] != 0 &&
      d['installation_id'] is String &&
      (d['installation_id'] as String).startsWith('win:') &&
      ['101', 'A4', 'A3'].contains(d['cassette_barcode']);
}

class Dispatches extends StatefulWidget {
  const Dispatches({
    super.key,
    required this.api,
    required this.fresh,
    required this.order,
    this.issue,
    this.profile,
    this.uncertain = false,
  });
  final BamDude api;
  final ValueListenable<bool> fresh;
  final Json order;
  final int? issue;
  final String? profile;
  final bool uncertain;
  @override
  State<Dispatches> createState() => _DispatchesState();
}

class _DispatchesState extends State<Dispatches> {
  BamDude get api => widget.api;
  late final session = api.sessionId;
  bool ready() =>
      mounted &&
      widget.fresh.value &&
      session == api.sessionId &&
      api.key.isEmpty;
  int page = 1;
  late int? id = widget.issue;
  String get path => '$_np/issues/$id';
  String get orderId => widget.order['id'].toString();
  List<Json> entries = [],
      shipments = [],
      profiles = [],
      jobs = [],
      documents = [],
      markings = [];
  List<Json> bridge = [];
  Json? note, booking, tracking;
  int place = 0;
  String? profile;
  String? expense;
  String? confirmedExpense() {
    final amount = tracking?['sender_kopecks'];
    return amount is int ? (amount / 100).toStringAsFixed(2) : null;
  }

  bool get validExpense {
    final value = expense;
    return value != null &&
        (value.isEmpty ||
            (RegExp(r'^[0-9]{1,8}(?:[.][0-9]{1,2})?$').hasMatch(value) &&
                double.parse(value) <= 10000000));
  }

  bool get pendingPrint =>
      printId != null &&
      (jobs.isEmpty ||
          jobs.any(
            (job) =>
                !['submitted', 'failed', 'cancelled'].contains(job['state']),
          ));

  String? error, printId;
  bool busy = false;
  String number = '';
  bool get active => ready() && !busy;
  Json? get report => shipments.firstWhereOrNull((s) => s['issue_id'] == id);
  Json? get selected => profiles.firstWhereOrNull((p) => p['name'] == profile);
  String get waybill => note?['waybill'] ?? '';
  int get places =>
      booking?['places'] ??
      asRows(note?['packing']?['groups'] ?? [])
          .fold<int>(0, (n, g) => n + (g['count'] as int))
          .clamp(1, 1000);
  @override
  void initState() {
    super.initState();
    profile = widget.profile;
    load();
  }

  Future<dynamic> optional(String path) async {
    try {
      return await api.readPath(path);
    } on FarmError catch (e) {
      if ([403, 404, 409].contains(e.status)) {
        error ??= explain(e);
        return null;
      }
      rethrow;
    }
  }

  Future<void> load({bool reset = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      note = null;
      booking = null;
      tracking = null;
      expense = null;
      documents = [];
      markings = [];
      bridge = [];
      shipments = [];
      entries = [];
      profiles = [];
      if (reset) {
        place = 0;
        printId = null;
        jobs = [];
        number = '';
      }
    });
    try {
      if (!ready()) throw changed;
      if (id == null) {
        final response = await api.readPath(
          'stock-issues/?project_id=$orderId&page=$page&per_page=25',
        );
        entries = asRows(response['items'])
            .where((e) => e['project_id'] == widget.order['id'])
            .toList();
      } else {
        final row = await api.readPath('stock-issues/$id') as Json;
        if (row['project_id'] != widget.order['id'] || row['id'] != id) {
          throw changed;
        }
        note = row;
        if (widget.order['drukarmy_request_id'] != null) {
          final da = await optional('drukarmy/orders/$orderId');
          shipments = asRows(da?['shipments'] ?? []);
          if (report?['state'] == 'there' && report?['report_id'] is int) {
            documents = asRows(
              await optional(
                    "drukarmy/reports/${report!['report_id']}/documents",
                  ) ??
                  [],
            );
          }
        }
        booking = await optional(path);
        if (booking?['waybill'] != null) {
          tracking = await optional('$path/tracking');
          markings = asRows(await optional('$path/markings') ?? []);
          if (markings.isNotEmpty) {
            try {
              bridge = asRows(await api.readPath('label-devices'))
                  .where((d) => parcelQueueReady(d, DateTime.now()))
                  .toList();
            } on FarmError {
              bridge = [];
            }
          }
        }
        profiles = asRows((await optional('$_np/profiles'))?['profiles'] ?? []);
        if (profiles.isNotEmpty) profile ??= profiles.first['name'];
        if (place > places) place = 0;
        if (printId != null) {
          jobs = asRows(await optional('$_np/print/$printId') ?? []);
        }
      }
    } catch (e) {
      error = explain(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> command(
    String title,
    String url,
    Json body, {
    String? print,
    String? details,
  }) async {
    if (!active) return;
    setState(() => busy = true);
    bool attempted = false;
    final ok = await perform(
      context,
      title,
      _join([note?['code'], waybill, details]),
      (open) async {
        if (attempted) throw changed;
        bool current() => open() && ready();
        if (!current() ||
            !const DeepCollectionEquality().equals(
              note,
              await api.readPath('stock-issues/$id'),
            )) {
          throw changed;
        }
        attempted = true;
        if (print != null) {
          printId = print;
          jobs = [];
        }
        if (url == '$path/retry') {
          try {
            final reply = await api.postPath(url, body, active: current);
            if (reply is! Map || reply['waybill'] == null) {
              return tr.parcelRetryBlocked;
            }
            return _join([tr.parcelNp, reply['waybill']]);
          } on FarmError {
            return tr.parcelRetryBlocked;
          }
        } else if (url == '$path/expense') {
          await api.recordParcelExpense(
            id!,
            body['operation'],
            body['paid_uah'],
            current,
          );
        } else {
          await api.postPath(url, body, active: current);
        }
        return print == null ? tr.msgRequestAccepted : tr.parcelSent;
      },
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (attempted || ok) await load();
  }

  Future<void> share(Json request) async {
    if (!active) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = await api.dispatchSheet(id!, request, ready);
      if (!mounted || !ready()) return;
      final box = context.findRenderObject()! as RenderBox;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(data, mimeType: 'application/pdf')],
          fileNameOverrides: ['dispatch-$id.pdf'],
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (e) {
      error = explain(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget action(Json rule, {Json? queue}) {
    final pdf = rule['destination'] == 'PDF';
    final one = rule['per_place'] == true && place != 0;
    final request = {'rule': rule, 'waybill': waybill, if (one) 'place': place};
    final info = _join([
      rule['kind'] == 'drukarmy' ? 'ДА' : 'НП',
      pdf
          ? 'PDF'
          : (queue == null
                ? profile
                : _join([
                    tr.parcelQuickBridge,
                    queue['name'] ?? queue['model'],
                  ])),
      rule['sheet'],
      "${rule['copies']}×",
      if (rule['per_place'] == true) one ? '#$place' : tr.parcelAll,
    ]);
    return OutlinedButton.icon(
      icon: Icon(pdf ? Icons.ios_share : Icons.print_outlined),
      label: Text(info),
      onPressed: !active || (!pdf && pendingPrint)
          ? null
          : () async {
              if (pdf) {
                await share(request);
                return;
              }
              if (queue != null && !parcelQueueReady(queue, DateTime.now())) {
                await load();
                return;
              }
              final op = _uuid.v4();
              await command(
                tr.parcelPrint,
                '$path/print',
                {...request, 'operation': op},
                print: op,
                details: info,
              );
            },
    );
  }

  List<Widget> detail() {
    final op = booking?['operation'];
    final travel = tracking?['tracking'];
    final verified = booking?['waybill'] == waybill && op != null;
    final da = report;
    final cost = travel?['carrier_kopecks'];
    final quoted = tracking?['estimated_uah'];
    final stamp = DateTime.tryParse(travel?['checked_at']?.toString() ?? '')
        ?.toLocal();
    final labels = markings
        .where((m) => m['place'] is int && m['place'] > 0)
        .map((m) => m['place'])
        .toSet();
    final hasDa = documents.any(
      (d) => d['current'] == true && d['kind'] == 'drukarmy',
    );
    final hasNp = place == 0
        ? labels.length == places && places > 0
        : labels.contains(place);
    return [
      _block(_join([note!['code'], note!['units']]), [
        SelectableText(
          _join([waybill, note!['recipient_name'], note!['delivery_details']]),
        ),
        Text('${tr.parcelPlaces} $places'),
        if (da != null)
          Text(_join([tr.parcelDa, da['state'], da['parcel'], da['reason']])),
        if (waybill.isEmpty &&
            booking?['refused'] == true &&
            booking?['can_retry'] == true &&
            op != null) ...[
          Text(tr.parcelRefusedNp),
          FilledButton.icon(
            icon: const Icon(Icons.refresh),
            onPressed: active
                ? () => command(
                    tr.parcelRetryNp,
                    '$path/retry',
                    {'operation': op},
                    details: _join([
                      tr.parcelRefusedNp,
                      note?['recipient_name'],
                      note?['delivery_details'],
                      tr.parcelPlaces,
                      places,
                    ]),
                  )
                : null,
            label: Text(tr.parcelRetryNp),
          ),
        ],
        if (travel != null)
          Text(
            _join([
              tr.parcelNp,
              travel['status'],
              if (stamp != null) stamp.toString().substring(0, 16),
            ]),
          ),
        if (verified && tracking != null) ...[
          if (quoted != null) Text(_join([tr.parcelEstimate, '≈ $quoted ₴'])),
          if (cost is int)
            Text(
              _join([tr.parcelTariff, '${(cost / 100).toStringAsFixed(2)} ₴']),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          const SizedBox(height: 8),
          TextFormField(
            initialValue: confirmedExpense() ?? '',
            enabled: active,
            maxLength: 11,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: tr.parcelPaid,
              helperText: tr.parcelPaidHint,
              helperMaxLines: 3,
              counterText: '',
              suffixText: '₴',
            ),
            onChanged: (v) =>
                setState(() => expense = v.trim().replaceAll(',', '.')),
          ),
          if (expense != null)
            OutlinedButton(
              onPressed: active && validExpense
                  ? () => command(
                      tr.parcelSaveCost,
                      '$path/expense',
                      {
                        'operation': op,
                        'paid_uah': expense!.isEmpty ? null : expense,
                      },
                      details: expense!.isEmpty ? tr.parcelUnset : '$expense ₴',
                    )
                  : null,
              child: Text(tr.parcelSaveCost),
            ),
        ],
        if (verified)
          OutlinedButton(
            onPressed: active
                ? () => command(tr.parcelRefresh, '$path/tracking', {})
                : null,
            child: Text(tr.parcelRefresh),
          ),
        if (booking?['needs_check'] == true) ...[
          Text(tr.parcelUnknown),
          _input(
            tr.parcelManual,
            number,
            (v) => setState(() => number = v.trim()),
            digits: true,
            max: 14,
          ),
          FilledButton(
            onPressed: active && _number.hasMatch(number)
                ? () => command(tr.parcelAttach, '$path/attach', {
                    'operation': op,
                    'number': number,
                  }, details: number)
                : null,
            child: Text(tr.parcelAttach),
          ),
        ],
      ]),
      if (_number.hasMatch(waybill))
        _block(tr.parcelSaved, [
          Text(
            "ДА · ${documents.where((d) => d['current'] == true).length}    НП · ${labels.length}/$places",
          ),
          if (da?['state'] == 'there' && da?['report_id'] != null)
            OutlinedButton(
              onPressed: active
                  ? () => command(
                      tr.parcelSaveDa,
                      "drukarmy/reports/${da!['report_id']}/documents/sticker",
                      {'waybill': waybill},
                    )
                  : null,
              child: Text(tr.parcelSaveDa),
            ),
          if (verified)
            OutlinedButton(
              onPressed: active
                  ? () => command(
                      tr.parcelSaveNp,
                      '$path/markings?operation=$op',
                      {},
                    )
                  : null,
              child: Text(tr.parcelSaveNp),
            ),
          _choice<int>(tr.parcelPlace, place, {
            0: tr.parcelAll,
            for (var i = 1; i <= places; i++) i: '#$i',
          }, (v) => setState(() => place = v)),
          if (hasNp && verified)
            for (final d in bridge)
              action({
                'kind': 'nova_poshta',
                'copies': 1,
                'sheet': d['cassette_barcode'],
                'destination': d['installation_id'],
                'per_place': true,
              }, queue: d),
          if (hasDa)
            action({
              'kind': 'drukarmy',
              'copies': 1,
              'sheet': '101',
              'destination': 'PDF',
              'per_place': true,
            }),
          if (hasNp)
            action({
              'kind': 'nova_poshta',
              'copies': 1,
              'sheet': '101',
              'destination': 'PDF',
              'per_place': true,
            }),
          if (profiles.isNotEmpty)
            _choice<String>(tr.parcelProfile, selected == null ? '' : profile, {
              '': tr.parcelNoPrint,
              for (final p in profiles)
                p['name'] as String: p['name'] as String,
            }, (v) => setState(() => profile = v)),
          if (selected != null)
            for (final rule in asRows(selected!['rules']))
              if (rule['kind'] == 'drukarmy' ? hasDa : hasNp)
                action(rule)
              else
                Text(
                  _join([
                    rule['kind'] == 'drukarmy' ? tr.parcelDa : tr.parcelNp,
                    tr.parcelNeedDoc,
                  ]),
                ),
          if (printId != null) ...[
            Text(tr.parcelSent),
            if (jobs.isEmpty) Text(tr.parcelCheck),
            for (final job in jobs) Text("#${job['id']} · ${job['state']}"),
            TextButton(
              onPressed: active ? () => load() : null,
              child: Text(tr.parcelPrintState),
            ),
          ],
        ]),
    ];
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.fresh,
    builder: (_, fresh, child) => Scaffold(
      appBar: AppBar(
        title: Text(tr.parcelHistory),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: busy || !fresh ? null : () => load(),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (widget.uncertain) Text(tr.parcelCheck),
            if (error != null) Text(error!),
            if (!fresh) Text(tr.msgDataChangedRefreshTheListAndCheck),
            if (busy && ModalRoute.isCurrentOf(context) == true)
              const LinearProgressIndicator(),
            if (id != null)
              TextButton(
                onPressed: busy
                    ? null
                    : () {
                        id = null;
                        load(reset: true);
                      },
                child: Text(tr.parcelHistory),
              ),
            if (id == null && !busy) ...[
              if (entries.isEmpty && error == null) Text(tr.parcelEmpty),
              for (final e in entries)
                ListTile(
                  title: Text(_join([e['code'], e['units']])),
                  subtitle: Text(_join([e['waybill'], e['created_at']])),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    id = e['id'];
                    load(reset: true);
                  },
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (page > 1)
                    TextButton(
                      onPressed: () {
                        page--;
                        load();
                      },
                      child: Text(tr.parcelPrevious),
                    ),
                  if (entries.length == 25)
                    TextButton(
                      onPressed: () {
                        page++;
                        load();
                      },
                      child: Text(tr.parcelNext),
                    ),
                ],
              ),
            ],
            if (note != null) ...detail(),
          ],
        ),
      ),
    ),
  );
}
