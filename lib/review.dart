import 'language.dart';

import 'package:material_ui/material_ui.dart';

import 'plate.dart';

class Review extends StatefulWidget {
  const Review({
    super.key,
    required this.name,
    required this.print,
    required this.onConfirm,
    this.live = false,
    this.onClose,
    this.header,
    this.onSkip,
    this.draft,
    this.onDraft,
  });
  final String name;
  final bool live;
  final WaitingPrint print;
  final ValueChanged<List<int>?> onConfirm;
  final VoidCallback? onClose;
  final Widget? header;
  final VoidCallback? onSkip;
  final List<int>? draft;
  final ValueChanged<List<int>?>? onDraft;
  @override
  State<Review> createState() => _ReviewState();
}

class _ReviewState extends State<Review> {
  late final counts = widget.draft?.toList() ?? widget.print.initial;
  late bool checked = widget.draft != null;
  void saveDraft() => widget.onDraft?.call(checked ? counts.toList() : null);
  void markAll(bool bad) => setState(() {
    checked = true;
    for (var i = 0; i < counts.length; i++) {
      counts[i] = bad ? widget.print.limit(i) : 0;
    }
    saveDraft();
  });
  @override
  Widget build(BuildContext context) {
    final p = widget.print;
    final bad = counts.fold(0, (a, b) => a + b);
    final total = p.parts.isEmpty
        ? p.quantity
        : p.parts.fold<int>(0, (n, part) => n + part.quantity);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.name,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                  tooltip: tr.msgClose,
                ),
            ],
          ),
          Text(tr.msgPcs((p.name).toString(), (total).toString())),
          if (p.orderCode != null)
            Text(tr.msgOrder500((p.orderCode).toString())),
          if (widget.header != null) widget.header!,
          const SizedBox(height: 20),
          if (p.canGrade) ...[
            Text(
              tr.msgDefectsByPart,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            for (var i = 0; i < counts.length; i++) ...[
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p.parts.isEmpty ? p.name : p.parts[i].name} × ${p.limit(i)}',
                    ),
                  ),
                  IconButton(
                    tooltip: tr.msgFewerDefects,
                    key: ValueKey('minus-$i'),
                    onPressed: counts[i] == 0
                        ? null
                        : () => setState(() {
                            checked = true;
                            counts[i]--;
                            saveDraft();
                          }),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Text(
                    '${counts[i]}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    tooltip: tr.msgMoreDefects,
                    key: ValueKey('plus-$i'),
                    onPressed: counts[i] >= p.limit(i)
                        ? null
                        : () => setState(() {
                            checked = true;
                            counts[i]++;
                            saveDraft();
                          }),
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
            ],
            const Divider(),
            Wrap(
              spacing: 10,
              children: [
                OutlinedButton(
                  onPressed: () => markAll(false),
                  child: Text(tr.msgAllGood),
                ),
                OutlinedButton(
                  onPressed: () => markAll(true),
                  child: Text(tr.msgAllDefective),
                ),
                if (checked)
                  TextButton(
                    onPressed: () => setState(() {
                      checked = false;
                      counts.setAll(0, p.initial);
                      saveDraft();
                    }),
                    child: Text(tr.msgUngraded276),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              checked
                  ? tr.msgGoodDefects(
                      (total - bad).toString(),
                      (bad).toString(),
                    )
                  : tr.msgNotGraded,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
          ] else
            Text(
              p.unchecked ? tr.msgClearPlateOnly : tr.msgResultAlreadyRecorded,
            ),
          const SizedBox(height: 18),
          Text(
            tr.msgRemoveAllPartsConfirmingMayStartThe,
            style: TextStyle(color: Color(0xffffbc74)),
          ),
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: () => widget.onConfirm(checked ? List.of(counts) : null),
            child: Text(
              tr.msgPlateIsClear((widget.name).toString()),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          if (widget.onSkip != null)
            OutlinedButton(
              onPressed: widget.onSkip,
              child: Text(tr.msgSkipPlate),
            ),
          if (!widget.live)
            Text(
              tr.msgDemoNoCommandsSentToPrinters,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12),
            ),
        ],
      ),
    );
  }
}
