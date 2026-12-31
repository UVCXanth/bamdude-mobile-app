import 'package:bamdude_mobile/alerts.dart';
import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/brief.dart';
import 'package:bamdude_mobile/labels.dart';
import 'package:bamdude_mobile/plate.dart';
import 'package:bamdude_mobile/walk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const printer = <String, dynamic>{
  'name': 'A1Mini-2',
  'id': 2,
  'connected': true,
  'state': 'FINISH',
  'current_archive_id': 15,
  'connector_identity': 'id2',
  'awaiting_plate_clear': true,
};

class WalkApi extends BamDude {
  WalkApi() : super('https://test.invalid');
  int writes = 0;
  bool changedPlate = false;
  @override
  Future<List<Json>> statuses(List<int> ids) async => [
    {...printer, if (changedPlate) 'current_archive_id': 16},
  ];
  @override
  Future<dynamic> readPath(String path, {String? identity}) async => <Json>[];
  @override
  Future<WaitingPrint> waiting(int id) async => const WaitingPrint(
    archiveId: 15,
    name: 'Fixture',
    quantity: 2,
    unchecked: true,
    gateToken: 'test',
  );
  @override
  Future<PlateClearResult> clear(
    int id,
    WaitingPrint held,
    List<int>? counts, {
    required bool Function() active,
  }) async {
    writes++;
    return const PlateClearResult(alreadyUsed: 1);
  }
}

void main() {
  test('Route follows the rack, new printers use natural order', () {
    final rows = <Json>[
      for (final i in [10, 2, 5, 1]) {'id': i, 'name': 'Mini-$i'},
    ];
    expect(rackOrder(rows, [99, 5, 1]).map((p) => p['id']), [5, 1, 2, 10]);
    expect(rows.first['id'], 10);
  });
  test('Labels are bound to this server and cannot request actions', () {
    final server = Uri.parse('https://farm.test:8080');
    expect(tagTarget(server, tagUri(server, 'printers', 12)), (
      type: 'printers',
      id: 12,
    ));
    for (final s in [
      'https://farm.test/printers/12',
      'https://farm.test:8080@evil.test/printers/12',
      'http://farm.test:8080/projects/1',
      'https://farm.test:8080/printers/12/clear-plate',
      'https://farm.test:8080/printers/1#stop',
      'https://farm.test:8080/printers/1?key=x',
      'https://farm.test:8080/projects/-1',
      'javascript:foo()',
    ]) {
      expect(tagTarget(server, s), isNull);
    }
  });
  test('Pending filament covers only a continuous prefix of known jobs', () {
    const Inventory inv = (
      remote: false,
      spools: <Json>[
        {'id': 71, 'label_weight': 3000, 'weight_used': 2670},
      ],
      links: <Json>[
        {'printer_id': 2, 'spool_id': 71, 'ams_id': 255},
      ],
    );
    final jobs = <Json>[
      for (final w in [180, 200, 20])
        {
          'position': w == 180
              ? 1
              : w == 200
              ? 2
              : 3,
          'printer_id': 2,
          'status': 'pending',
          'filament_used_grams': w,
        },
    ];
    expect(supply(printer, jobs.reversed.toList(), inv), (
      left: 330,
      need: 400,
      fits: 1,
      reason: null,
    ));
    for (final p in <Json>[
      {'connected': false},
      {'state': 'RUNNING'},
      {
        'vt_tray': [{}, {}],
      },
      {
        'ams': [{}],
      },
    ]) {
      expect(supply({...printer, ...p}, jobs, inv).fits, isNull);
    }
    jobs.first['filaments'] = [{}, {}];
    expect(supply(printer, jobs, inv).fits, isNull);
    jobs.last.remove('filament_used_grams');
    expect(supply(printer, jobs, inv).need, isNull);
  });
  test(
    'Finishing alert obeys threshold and ignores disconnected estimates',
    () {
      final p = <String, dynamic>{
        'state': 'RUNNING',
        'connected': true,
        'remaining_time': 10,
      };
      expect(operatorEvent(p, 10, false), isNotNull);
      expect(operatorEvent(p, 0, false), isNull);
      p['connected'] = false;
      expect(operatorEvent(p, 10, false), isNull);
      expect(operatorEvent(p, 10, true), 'Немає зв’язку');
      expect(finishing([p]), isEmpty);
    },
  );
  testWidgets(
    'Walk revisits skipped printer but cannot clear a replaced plate',
    (t) async {
      final api = WalkApi();
      addTearDown(api.close);
      final fresh = ValueNotifier(true);
      await t.pumpWidget(
        MaterialApp(
          home: WalkPage(
            api: api,
            candidates: const [printer],
            current: (_) => printer,
            fresh: fresh,
            record: (_) {},
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label);
        await Scrollable.ensureVisible(t.element(f), alignment: .5);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('Пропустити стіл');
      await tap('Повернутися до пропущених');
      await tap('Усе годне');
      api.changedPlate = true;
      await tap('Стіл A1Mini-2 очищено');
      expect(find.text('Звірити з сервером'), findsOneWidget);
      expect(api.writes, 0);
    },
  );
  testWidgets(
    'Walk keeps a booking warning without retrying a successful clear',
    (t) async {
      final records = <String>[];
      final api = WalkApi();
      addTearDown(api.close);
      final fresh = ValueNotifier(true);
      await t.pumpWidget(
        MaterialApp(
          home: WalkPage(
            api: api,
            candidates: const [printer],
            current: (_) => printer,
            fresh: fresh,
            record: records.add,
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label);
        await Scrollable.ensureVisible(t.element(f), alignment: .5);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('Усе годне');
      await tap('Стіл A1Mini-2 очищено');
      expect(api.writes, 1);
      expect(records.single, contains('Бракованих деталей'));
      expect(find.textContaining('Бракованих деталей'), findsOneWidget);
    },
  );
}
