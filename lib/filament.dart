import 'language.dart';

import 'package:material_ui/material_ui.dart';

import 'bamdude.dart';
import 'main.dart' show mint, dim, amber;

// Same slot numbers as BamDude's externalSlotIndex. Do not collapse a
// single right-hand feed (255) onto the left-hand assignment (254).
int? externalIndex(int id) => switch (id) {
  254 || 255 => id - 254,
  >= 247 && <= 253 => id - 247 + 2,
  _ => null,
};

String? _value(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;

String? stockWeight(Json? spool) {
  final total = spool?['label_weight'], used = spool?['weight_used'];
  if (total is! num || total <= 0 || used is! num || used < 0) return null;
  final left = (total - used).clamp(0, total);
  return tr.msgGG(
    (left.round()).toString(),
    (total.round()).toString(),
    ((100 * left / total).round()).toString(),
  );
}

class FilamentSlot extends StatelessWidget {
  const FilamentSlot({
    super.key,
    required this.tray,
    required this.assignment,
    this.label,
  });
  final Json? tray, assignment;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final actual = (tray?['actual'] as Json?) ?? tray;
    final live =
        _value(actual?['tray_sub_brands']) ?? _value(actual?['tray_type']);
    final empty =
        live == null &&
        (tray?['exists'] == false ||
            (tray?['exists'] == null &&
                const [9, 10].contains(tray?['state'])));
    final spool = assignment?['spool'] as Json?;
    final stock = [
      _value(spool?['brand']),
      _value(spool?['material']) ?? _value(spool?['slicer_filament_name']),
      _value(spool?['color_name']),
    ].nonNulls.join(' · ');
    final color =
        (_value(spool?['rgba']) ?? _value(actual?['tray_color']) ?? '')
            .replaceFirst('#', '');
    final rgb = color.length < 6
        ? null
        : int.tryParse(color.substring(0, 6), radix: 16);
    final grams = tray?['remain_g'], percent = tray?['remain'];
    final reported = [
      if (grams is num && grams >= 0) tr.msgG((grams.round()).toString()),
      if (percent is num && percent > 0 && percent <= 100)
        '${percent.round()}%',
    ].join(' · ');
    final weight = stockWeight(spool);
    final pending = assignment?['pending_config'] == true;
    final source = assignment?['spoolman_spool_id'] != null
        ? 'Spoolman'
        : tr.msgInventory;
    final title = stock.isNotEmpty
        ? stock
        : live ?? (empty ? tr.msgSlotEmpty : tr.msgNoData);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          if (label != null)
            Text('$label   ', style: const TextStyle(color: dim)),
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: dim),
              color: rgb == null ? null : Color(0xff000000 | rgb),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: stock.isEmpty && live == null ? dim : null,
                  ),
                ),
                if (assignment != null)
                  Text(
                    '$source · ${weight ?? tr.msgUnknownWeight206}',
                    style: const TextStyle(color: mint, fontSize: 15),
                  ),
                if (empty && stock.isNotEmpty)
                  Text(
                    tr.msgEmptySlotSpoolAssigned,
                    style: TextStyle(color: amber),
                  )
                else if (pending)
                  Text(tr.msgSetupPending, style: TextStyle(color: amber))
                else if (!empty && weight == null && reported.isNotEmpty)
                  Text(
                    tr.msgPrinter209((reported).toString()),
                    style: const TextStyle(color: dim),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

List<Widget> externalSlots(
  List trays,
  SlotAssignments assignments, {
  void Function(int)? onPick,
  Widget Function(int)? quickChange,
}) {
  final wired = <int, Json>{};
  for (final t in trays.cast<Json>()) {
    final index = externalIndex(t['id'] as int? ?? 254);
    if (index != null) wired[index] = t;
  }
  final indices = {
    ...wired.keys,
    for (final slot in assignments.keys)
      if (slot.$1 == 255) slot.$2,
  }.toList()..sort();
  if (indices.isEmpty) {
    return [
      Text(tr.msgNoData, style: TextStyle(color: dim)),
      if (onPick != null)
        TextButton(onPressed: () => onPick(0), child: Text(tr.msgAssignSpool)),
    ];
  }
  return [
    for (final i in indices) ...[
      FilamentSlot(
        tray: wired[i],
        assignment: assignments[(255, i)],
        label: indices.length == 1
            ? null
            : switch (i) {
                0 => 'L',
                1 => 'R',
                _ => '${i + 1}',
              },
      ),
      if (quickChange != null) quickChange(i),
      if (onPick != null)
        TextButton.icon(
          onPressed: () => onPick(i),
          icon: const Icon(Icons.link),
          label: Text(tr.msgSpoolInventory((i + 1).toString())),
        ),
    ],
  ];
}
