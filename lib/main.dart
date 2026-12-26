import 'language.dart';

import 'package:material_ui/material_ui.dart';

import 'plate.dart';
import 'review.dart';
import 'connect.dart';
import 'alerts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await restoreLanguage();
  await initAndroid();
  runApp(const FarmApp(home: Connect()));
}

const mint = Color(0xff65e2c4);
const amber = Color(0xffffbc74);
const panel = Color(0xff1a1e24);
const dim = Color(0xffa5afbe);

class FarmApp extends StatelessWidget {
  const FarmApp({super.key, this.home = const Farm()});
  final Widget home;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: language,
    builder: (_, locale, _) => MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      debugShowCheckedModeBanner: false,
      title: 'BamDude Mobile',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xff101216),
        colorScheme: const ColorScheme.dark(
          primary: mint,
          onPrimary: Color(0xff102720),
          surface: panel,
        ),
      ),
      home: home,
    ),
  );
}

final names = [
  for (var n = 1; n <= 12; n++) 'A1Mini-$n',
  for (var n = 1; n <= 5; n++) 'P1S-$n',
  'P2S-01',
  'H2D',
];
const progress = [
  86,
  73,
  61,
  0,
  44,
  38,
  57,
  35,
  29,
  0,
  24,
  16,
  0,
  78,
  51,
  0,
  34,
  0,
  12,
];

class Farm extends StatefulWidget {
  const Farm({super.key});
  @override
  State<Farm> createState() => _FarmState();
}

class _FarmState extends State<Farm> {
  bool stale = false;
  String? selected;
  final waiting = {...demoPlates};
  final receipts = <String, String>{};

  void submit(String name, WaitingPrint print, List<int>? counts) {
    if (stale || waiting[name] != print) return;
    // Demo only. Validate the wire payload locally. No transport or command queue.
    print.answer(counts);
    final bad = counts?.fold(0, (a, b) => a + b);
    setState(() {
      receipts[name] = bad == null
          ? tr.msgUngraded276
          : tr.msgGoodDefects(
              (print.quantity - bad).toString(),
              (bad).toString(),
            );
      waiting.remove(name);
      selected = null;
    });
  }

  void open(String name, WaitingPrint print, bool wide) {
    if (wide) {
      setState(() => selected = name);
    } else {
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: Review(
            name: name,
            print: print,
            onConfirm: (counts) {
              Navigator.pop(sheet);
              submit(name, print, counts);
            },
            onClose: () => Navigator.pop(sheet),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = progress.where((n) => n > 0).length - 1;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, size) {
            final wide = size.maxWidth >= 760;
            final current = selected ?? waiting.keys.firstOrNull;
            final list = ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    const Icon(Icons.layers_outlined, color: mint),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr.msgBamDudeDEMO,
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => setState(() => stale = !stale),
                      icon: Icon(
                        stale ? Icons.cloud_off : Icons.wifi,
                        size: 18,
                        color: stale ? amber : mint,
                      ),
                      label: Text(
                        stale ? tr.msgOffline : tr.msgOnline,
                        style: TextStyle(color: stale ? amber : mint),
                      ),
                    ),
                  ],
                ),
                Text(
                  tr.msgFarm,
                  style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                ),
                Text(
                  tr.msgPrintersPrintingReady(
                    (names.length).toString(),
                    (running).toString(),
                    (waiting.length).toString(),
                  ),
                  style: const TextStyle(color: dim),
                ),
                if (stale)
                  Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Text(
                      tr.msgCachedDataConfirmationUnavailable,
                      style: TextStyle(color: amber),
                    ),
                  ),
                const SizedBox(height: 20),
                for (final entry in waiting.entries)
                  Card(
                    color: panel,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            entry.key,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            tr.msgPcs(
                              (entry.value.name).toString(),
                              (entry.value.quantity).toString(),
                            ),
                            style: const TextStyle(color: dim),
                          ),
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
                            key: ValueKey(entry.key),
                            onPressed: stale
                                ? null
                                : () => open(entry.key, entry.value, wide),
                            icon: const Icon(Icons.inventory_2_outlined),
                            label: Text(tr.msgCollectPrint275),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (receipts.isNotEmpty) ...[
                  for (final r in receipts.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.check_circle_outline,
                        color: mint,
                      ),
                      title: Text(tr.msgPlateCleared283((r.key).toString())),
                      subtitle: Text(r.value),
                    ),
                  TextButton(
                    onPressed: () => setState(() {
                      receipts.clear();
                      waiting.addAll(demoPlates);
                      selected = null;
                    }),
                    child: Text(tr.msgRestartDemo),
                  ),
                ],
                const SizedBox(height: 12),
                for (final i in [
                  6,
                  15,
                  for (int j = 0; j < names.length; j++)
                    if (j != 6 && j != 15 && !demoPlates.containsKey(names[j]))
                      j,
                ])
                  PrinterRow(index: i, stale: stale),
              ],
            );
            if (!wide) return list;
            return Row(
              children: [
                Expanded(child: list),
                const VerticalDivider(width: 1),
                Expanded(
                  child: current == null || stale
                      ? Center(
                          child: Text(
                            stale ? tr.msgDisconnected : tr.msgAllPlatesChecked,
                          ),
                        )
                      : Align(
                          alignment: Alignment.topCenter,
                          child: Review(
                            key: ValueKey('review-$current'),
                            name: current,
                            print: waiting[current]!,
                            onConfirm: (counts) =>
                                submit(current, waiting[current]!, counts),
                          ),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class PrinterRow extends StatelessWidget {
  const PrinterRow({super.key, required this.index, required this.stale});
  final int index;
  final bool stale;
  @override
  Widget build(BuildContext context) {
    final pct = progress[index];
    final (label, tone) = switch (index) {
      6 => (tr.msgPausedOutOfFilament, amber),
      15 => (tr.msgOffline, dim),
      _ when pct == 0 => (tr.msgIdle287, const Color(0xff8cbaff)),
      _ => (tr.msgPrinting288((pct).toString()), mint),
    };
    final color = stale ? dim : tone;
    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(
                  names[index],
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(label, style: TextStyle(color: color)),
              ],
            ),
            if (pct > 0) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: pct / 100,
                color: color,
                borderRadius: BorderRadius.circular(4),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
