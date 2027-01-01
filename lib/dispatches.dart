part of 'shipping.dart';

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
  Json? note, booking, tracking;
  int place = 0;
  late String profile = widget.profile ?? '';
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
      documents = [];
      markings = [];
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
        }
        profiles = asRows((await optional('$_np/profiles'))?['profiles'] ?? []);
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
        await api.postPath(url, body, active: current);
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

  Widget action(Json rule) {
    final pdf = rule['destination'] == 'PDF';
    final one = rule['per_place'] == true && place != 0;
    final request = {'rule': rule, 'waybill': waybill, if (one) 'place': place};
    final info = _join([
      rule['kind'] == 'drukarmy' ? 'ДА' : 'НП',
      rule['destination'],
      rule['sheet'],
      "${rule['copies']}×",
      if (rule['per_place'] == true) one ? '#$place' : tr.parcelAll,
    ]);
    return OutlinedButton.icon(
      icon: Icon(pdf ? Icons.ios_share : Icons.print_outlined),
      label: Text(info),
      onPressed: !active
          ? null
          : () async {
              if (pdf) {
                await share(request);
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
    return [
      _block(_join([note!['code'], note!['units']]), [
        SelectableText(
          _join([waybill, note!['recipient_name'], note!['delivery_details']]),
        ),
        Text('${tr.parcelPlaces} $places'),
        if (da != null)
          Text(_join([tr.parcelDa, da['state'], da['parcel'], da['reason']])),
        if (travel != null)
          Text(_join([tr.parcelNp, travel['status'], travel['checked_at']])),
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
            "ДА · ${documents.where((d) => d['current'] == true).length}    НП · ${markings.length}/$places",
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
          if (documents.any(
            (d) => d['current'] == true && d['kind'] == 'drukarmy',
          ))
            action({
              'kind': 'drukarmy',
              'copies': 1,
              'sheet': '101',
              'destination': 'PDF',
              'per_place': true,
            }),
          if (markings.isNotEmpty)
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
            for (final rule in asRows(selected!['rules'])) action(rule),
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
