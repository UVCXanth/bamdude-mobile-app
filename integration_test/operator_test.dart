import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:bamdude_mobile/session.dart';

import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/live.dart';
import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/connect.dart' show Connect;
import 'package:bamdude_mobile/plate.dart';
import 'package:bamdude_mobile/language.dart';

// A fixture only. No credentials, no LAN and no writes outside the local test.
class Demo extends BamDude {
  Demo() : super('https://preview.invalid');
  final cleared = <int>[];
  @override
  Future<List<int>> printers() async => List.generate(19, (i) => i + 1);
  @override
  Future<WebSocket> events() async => throw const FarmError('offline');
  @override
  Future<List<Json>> statuses(List<int> ids) async => [
    for (final i in ids)
      {
        'id': i,
        'connector_identity': 'fixture-$i',
        'name': names[i - 1],
        'connected': i != 17,
        'state': i < 5
            ? 'FINISH'
            : i == 6
            ? 'PAUSE'
            : i == 7
            ? 'FAILED'
            : i == 12
            ? 'IDLE'
            : 'RUNNING',
        'awaiting_plate_clear': i < 5 && !cleared.contains(i),
        'subtask_name': 'Demo Rocket · PETG',
        'current_archive_id': 100 + i,
        'remaining_time': (i - 4) * 12,
        'progress': (110 - 5 * i).clamp(1, 100),
        'hms_errors': [],
      },
  ];
  @override
  Future<WaitingPrint> waiting(int id) async => WaitingPrint.fromJson({
    'archive_id': 100 + id,
    'gate_token': 'demo$id',
    'status': 'completed',
    'print_name': 'Кріплення · PETG',
    'quantity': 8,
    'outcome_unchecked': true,
    'defective_count': 0,
    'parts': <Json>[],
    'repeat_order_code': 'DEMO-01',
  });
  @override
  Future<PlateClearResult> clear(
    int id,
    WaitingPrint held,
    List<int>? counts, {
    required bool Function() active,
  }) async {
    expectSync(active(), isTrue);
    expectSync(held.archiveId, id + 100);
    expectSync(counts, [1]);
    cleared.add(id);
    return const PlateClearResult();
  }

  List<Json> get pending => [
    for (int i = 1; i < 8; i++)
      {
        'id': i,
        'position': 1,
        'printer_id': i,
        'status': 'pending',
        'library_file_name': 'Demo Rocket',
        'print_time_seconds': 14040,
        'filament_used_grams': 112,
      },
  ];
  @override
  Future<dynamic> readPath(String path, {String? identity}) async {
    if (path == 'queues/') {
      return <Json>[
        for (int i = 1; i <= 19; i++)
          {
            'id': i,
            'printer_id': i,
            'printer_name': names[i - 1],
            'is_paused': false,
          },
      ];
    }
    if (path.startsWith('queue/?status=')) return pending;
    if (path.startsWith('auto-queue/?status=')) return <Json>[];
    if (path == 'queue/forecast') return {'printers': <Json>[]};
    if (path == 'queue/todo') return {'groups': <Json>[]};
    if (path.startsWith('queue/timeline')) return {'bars': <Json>[]};
    if (path == 'projects/1') {
      final row = (await readPath('projects/?'))['items'].first as Json;
      return {
        ...row,
        'figures': {
          ...row,
          'dispatch': {
            'ordered': 100,
            'issued': 40,
            'outstanding': 60,
            'available': 32,
            'shortfall': 28,
            'held': 15,
          },
        },
        'lines': <Json>[],
      };
    }
    if (path.startsWith('projects/?')) {
      return {
        'items': <Json>[
          {
            'id': 1,
            'name': 'Demo Rocket',
            'code': 'DEMO-01',
            'stage': 'printing',
            'status': 'active',
            'covered_units': 72,
            'ordered': 100,
            'remaining': 28,
            'issued_units': 40,
            'held_units': 15,
            'printed': 72,
            'defective': 3,
            'from_stock_units': 0,
            'prints_in_progress': 6,
            'prints_queued': 12,
          },
        ],
        'meta': {'last_page': 1},
      };
    }
    throw const FarmError('Немає даних');
  }
}

Future<(DateTime, DateTime)> holdSession() => withSessionLock(() async {
  final start = DateTime.now();
  await Future<void>.delayed(const Duration(milliseconds: 350));
  return (start, DateTime.now());
});

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const english = bool.fromEnvironment('DEMO_EN');
  testWidgets('Android serializes session writes across isolates', (t) async {
    if (!Platform.isAndroid) return;
    final spans = await Future.wait([Isolate.run(holdSession), holdSession()]);
    spans.sort((a, b) => a.$1.compareTo(b.$1));
    expect(spans.last.$1.isBefore(spans.first.$2), isFalse);
  });
  testWidgets('Restores a saved session before connecting to the network', (
    t,
  ) async {
    const server = 'http://preview.invalid';
    FlutterSecureStorage.setMockInitialValues({
      'bamdude.language': english ? 'en' : 'uk',
      sessionKey: jsonEncode({
        'server': server,
        'key': '',
        'access': 'fixture-access',
        'refresh': 'fixture-refresh',
        'interval': 20,
        'trust': true,
      }),
    });
    await restoreLanguage();
    expect(language.value, const Locale(english ? 'en' : 'uk'));
    await t.pumpWidget(const FarmApp(home: Connect()));
    await t.pumpAndSettle();
    expect(find.text(server), findsOneWidget);
    expect(find.text(tr.msgTrustNetworkAndSignIn), findsOneWidget);
    final savedSession = await readSession();
    expect(savedSession?['id'], isNotEmpty);
    expect(savedSession?['refresh'], 'fixture-refresh');

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const FarmApp(home: Connect()));
    await t.pumpAndSettle();
    expect(find.text(tr.msgTrustNetworkAndSignIn), findsOneWidget);
    expect((await readSession())?['id'], savedSession?['id']);
    await t.pumpWidget(const SizedBox());
    FlutterSecureStorage.setMockInitialValues({});
  });
  testWidgets('Operator walkthrough on an isolated farm', (t) async {
    language.value = const Locale(english ? 'en' : 'uk');
    final demo = Demo();
    final key = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: FarmApp(
          home: LiveFarm(
            api: demo,
            interval: 60,
            save: (_) async {},
            disconnect: () async {},
            onInterval: (_) {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> capture(String name) async {
      if (!Platform.isAndroid && !Platform.isIOS) return;
      final surface =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final im = await surface.toImage(pixelRatio: 1.5);
      final png = await im.toByteData(format: ui.ImageByteFormat.png);
      final path = '${Directory.systemTemp.path}/bd-$name.png';
      await File(path).writeAsBytes(png!.buffer.asUint8List());
      debugPrint('capture: $path');
      im.dispose();
    }

    Future<void> tap(String text) async {
      final target = find.textContaining(text).last;
      await Scrollable.ensureVisible(t.element(target), alignment: 0.55);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await capture('farm');
    await tap(english ? 'Start round' : 'Почати обхід');
    await capture('walk');
    await tap(english ? 'All good' : 'Усе годне');
    expect(
      find.textContaining(english ? 'Good 8' : 'Годних 8'),
      findsOneWidget,
    );
    final addDefect = find.byKey(const ValueKey('plus-0'));
    await t.ensureVisible(addDefect);
    await t.tap(addDefect);
    await t.pumpAndSettle();
    expect(find.text(tr.msgGoodDefects('7', '1')), findsOneWidget);
    await capture('defect');
    await tap(english ? 'A1Mini-1 plate is clear' : 'Стіл A1Mini-1 очищено');
    expect(demo.cleared, [1]);
    expect(find.text('A1Mini-2'), findsOneWidget);
    await tap(english ? 'Skip plate' : 'Пропустити стіл');
    expect(find.text('A1Mini-3'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(english ? 'Tasks' : 'Задачі');
    await capture('tasks');
    await tap(english ? 'Plan' : 'План');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    final nav = find.byWidgetPredicate(
      (w) => w is NavigationBar || w is NavigationRail,
    );
    await t.tap(
      find
          .descendant(
            of: nav,
            matching: find.byIcon(Icons.format_list_numbered),
          )
          .last,
    );
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await t.enterText(find.byType(TextField), 'A1Mini-1');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == 'A1Mini-1'),
      findsOneWidget,
    );
    expect(find.textContaining('Demo Rocket'), findsWidgets);
    await capture('queue');
    await t.tap(
      find
          .descendant(
            of: nav,
            matching: find.byIcon(Icons.inventory_2_outlined),
          )
          .last,
    );
    await t.pumpAndSettle();
    expect(find.textContaining('Demo Rocket'), findsWidgets);
    await capture('orders');
    await tap('Demo Rocket');
    expect(find.text(tr.msgIssuedOf('40', '100')), findsOneWidget);
    await capture('dispatch');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    if (const bool.fromEnvironment('KEEP_PREVIEWS')) {
      await Future<void>.delayed(const Duration(seconds: 15));
    }
    await t.tap(
      find.descendant(of: nav, matching: find.byIcon(Icons.more_horiz)).last,
    );
    await t.pumpAndSettle();
    expect(find.text(english ? 'Files' : 'Файли'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    demo.close();
  });
}
