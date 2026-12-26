import 'language.dart';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'bamdude.dart';
import 'actions.dart';
import 'filament.dart';
import 'main.dart' show dim, mint, amber;

num? available(Json? s) {
  final total = s?['label_weight'], used = s?['weight_used'];
  if (total is! num || total <= 0 || used is! num || used < 0) return null;
  return (total - used).clamp(0, total);
}

String spoolTitle(Json s) => [
  '#${s["id"]}',
  s['brand'],
  s['material'],
  s['color_name'],
].nonNulls.join(' ');
String slotName(int unit, int slot) => unit == 255
    ? tr.msgExternal((slot + 1).toString())
    : 'AMS ${unit + 1} · ${slot + 1}';

class StockPage extends StatefulWidget {
  const StockPage(
    this.api, {
    super.key,
    this.printer,
    this.unit = 255,
    this.slot = 0,
  });
  final BamDude api;
  final Json? printer;
  final int unit, slot;
  @override
  State<StockPage> createState() => _StockPageState();
}

class _StockPageState extends State<StockPage> {
  late Future<Inventory> data = widget.api.inventory();
  final input = TextEditingController();
  String filter = '';
  bool get picking => widget.printer != null;
  late bool free = picking;
  void reload() => setState(() {
    data = widget.api.inventory();
  });
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> scan(Inventory inv) async {
    bool detected = false;
    final label = await Navigator.push<Label>(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('QR · BamDude')),
          body: MobileScanner(
            onDetect: (event) {
              if (detected || !ctx.mounted) return;
              for (final b in event.barcodes) {
                final l = spoolLabel(b.rawValue ?? '');
                if (l != null) {
                  detected = true;
                  Navigator.pop(ctx, l);
                  return;
                }
              }
              ScaffoldMessenger.of(ctx)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(content: Text(tr.msgBamDudeV2LabelRequired)),
                );
            },
          ),
        ),
      ),
    );
    if (label == null || !mounted) return;
    try {
      final s = await widget.api.scanLabel(label);
      if (!inv.spools.any((e) => e['id'] == label.id) || s['id'] != label.id) {
        throw changed;
      }
      if (!mounted) return;
      if (picking && inv.links.every((e) => e['spool_id'] != label.id)) {
        await change(inv, s, label);
      } else {
        setState(() {
          free = false;
          filter = input.text = '#${label.id}';
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(explain(e))));
      }
    }
  }

  Json? current(Inventory i) => i.links
      .where(
        (e) =>
            e['printer_id'] == widget.printer?['id'] &&
            e['ams_id'] == widget.unit &&
            e['tray_id'] == widget.slot,
      )
      .firstOrNull;
  Future<void> change(Inventory i, Json? spool, [Label? label]) async {
    final old = current(i), p = widget.printer!;
    final oldId = old?[i.remote ? 'spoolman_spool_id' : 'spool_id'];
    final sent = await perform(
      context,
      spool == null ? tr.msgUnassignSpool : tr.msgAssignSpool516,
      [
        p['name'],
        slotName(widget.unit, widget.slot),
        if (old != null) tr.msgCurrently517((oldId).toString()),
        if (spool != null) spoolTitle(spool),
        tr.msgVerifyThePhysicalSpoolAndSlotBamDude,
      ].join('\n'),
      (a) async {
        await widget.api.setSlot(
          p,
          widget.unit,
          widget.slot,
          old,
          spool,
          i.remote,
          a,
          label: label,
        );
        return tr.msgAssignmentVerified;
      },
      onFailure: (_) {
        if (mounted) reload();
      },
    );
    if (sent && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        picking ? slotName(widget.unit, widget.slot) : tr.msgInventory,
      ),
      actions: [tool(tr.msgRefresh, Icons.refresh, reload)],
    ),
    body: FutureBuilder(
      future: data,
      builder: (ctx, s) {
        if (s.hasError) return problem(s.error!, reload);
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final i = s.data!, key = i.remote ? 'spoolman_spool_id' : 'spool_id';
        final links = {for (final l in i.links) l[key]: l}, old = current(i);
        final list = i.spools
            .where(
              (e) =>
                  (!free || !links.containsKey(e['id'])) &&
                  (filter.startsWith('#')
                      ? filter == '#${e["id"]}'
                      : '${spoolTitle(e)} ${e["storage_location"] ?? ""} ${e["lot"] ?? ""}'
                            .toLowerCase()
                            .contains(filter)),
            )
            .toList();
        final weights = list.map(available).nonNulls.toList();
        final kg = weights.fold<num>(0, (a, b) => a + b) / 1000;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (picking)
                    Text(
                      widget.printer!['name'],
                      style: const TextStyle(color: mint),
                    ),
                  if (picking && old != null)
                    TextButton.icon(
                      onPressed: () => change(i, null),
                      icon: const Icon(Icons.link_off),
                      label: Text(tr.msgUnassign((old[key]).toString())),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: input,
                          onChanged: (v) =>
                              setState(() => filter = v.toLowerCase().trim()),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: tr.msgMaterialColorID,
                            suffixIcon: tool(tr.msgReset, Icons.clear, () {
                              input.clear();
                              setState(() => filter = '');
                            }),
                          ),
                        ),
                      ),
                      if (!i.remote)
                        tool(
                          tr.msgScanQR219,
                          Icons.qr_code_scanner,
                          () => scan(i),
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        label: Text(tr.msgIdle),
                        selected: free,
                        onSelected: (v) => setState(() => free = v),
                      ),
                      Text(
                        tr.msgPcsKg(
                          (list.length).toString(),
                          (kg.toStringAsFixed(2)).toString(),
                          (weights.length == list.length ? "" : " + ?")
                              .toString(),
                        ),
                        style: const TextStyle(
                          color: mint,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 110),
                itemCount: list.length,
                itemBuilder: (_, n) {
                  final e = list[n], l = links[e['id']], left = available(e);
                  final color = (e['rgba'] ?? '').toString().replaceFirst(
                    '#',
                    '',
                  );
                  final rgb = color.length < 6
                      ? null
                      : int.tryParse(color.substring(0, 6), radix: 16);
                  return ListTile(
                    onTap: picking && l == null && left != 0
                        ? () => change(i, e)
                        : null,
                    leading: Icon(
                      Icons.album,
                      color: rgb == null ? dim : Color(0xff000000 | rgb),
                      shadows: const [
                        Shadow(color: Colors.white54, blurRadius: 3),
                      ],
                    ),
                    title: Text(spoolTitle(e)),
                    subtitle: Text(
                      [
                        stockWeight(e) ?? tr.msgUnknownWeight524,
                        if (l != null)
                          '${l["printer_name"] ?? l["printer_id"]} · ${slotName(l["ams_id"], l["tray_id"])}'
                        else
                          e['storage_location'],
                      ].nonNulls.join('\n'),
                      style: TextStyle(
                        color: left != null && left < 100 ? amber : dim,
                      ),
                    ),
                    trailing: picking && l == null && left != 0
                        ? const Icon(Icons.add_circle_outline, color: mint)
                        : null,
                  );
                },
              ),
            ),
          ],
        );
      },
    ),
  );
}
