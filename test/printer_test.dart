import 'dart:typed_data';

import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/filament.dart';
import 'package:bamdude_mobile/live.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/plate.dart';
import 'package:bamdude_mobile/printer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const running = <String, dynamic>{
  'id': 2,
  'connector_identity': 'abc',
  'name': 'A1Mini-2',
  'state': 'RUNNING',
  'connected': true,
  'awaiting_plate_clear': false,
  'progress': 40,
  'subtask_name': 'Part',
  'current_archive_id': 23,
  'temperatures': {'nozzle': 220, 'bed': 65, 'nozzle_target': 230},
  'temperature_limits': {
    'bed': [20, 80],
  },
  'hms_errors': [],
  'chamber_light': true,
  'has_chamber_light': true,
  'ams': [
    {
      'id': 0,
      'tray': [
        {'id': 0, 'tray_type': 'PETG', 'tray_color': '101010FF'},
      ],
    },
  ],
};

class Fake extends BamDude {
  Fake() : super('https://test.invalid');
  Json row = running;
  int frames = 0;
  bool denyStock = false;
  @override
  Future<List<int>> printers() async => [2];
  @override
  Future<SlotAssignments> assignments(int id) async {
    if (denyStock) throw const FarmError('Denied', 403);
    return {
      (255, 0): {
        'printer_id': id,
        'spool': {
          'material': 'PETG',
          'color_name': 'Чорний',
          'brand': '333 Print',
          'label_weight': 3000,
          'weight_used': 1160,
        },
      },
    };
  }

  @override
  Future<List<Json>> statuses(List<int> ids) async => [row];
  @override
  Future<List<Json>> queue(int id) async => [
    {'archive_name': 'Next $id', 'position': 1, 'print_time_seconds': 4500},
  ];
  @override
  Future<WaitingPrint> waiting(int id) async => demoPlates['A1Mini-4']!;
  @override
  Future<Uint8List> picture(
    int id,
    String? identity, {
    required bool camera,
  }) async {
    if (camera) frames++;
    throw const FarmError('Камера недоступна');
  }
}

void main() {
  test('Stock uses net weight, retains zero and ignores reset baseline', () {
    expect(
      stockWeight({
        'label_weight': 3000,
        'weight_used': 1160,
        'weight_used_baseline': 800,
      }),
      '1840 г / 3000 г · 61%',
    );
    expect(
      stockWeight({'label_weight': 3000, 'weight_used': 3000.2}),
      '0 г / 3000 г · 0%',
    );
    expect(stockWeight({'label_weight': 3000}), isNull);
    expect(stockWeight({'label_weight': 0, 'weight_used': 10}), isNull);
    expect(externalIndex(247), 2);
    expect(externalIndex(253), 8);
    expect(externalIndex(254), 0);
    expect(externalIndex(255), 1);
  });
  testWidgets(
    'An external assignment survives missing telemetry and never takes an AMS slot',
    (t) async {
      await t.binding.setSurfaceSize(const Size(320, 760));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = Fake();
      addTearDown(api.close);
      await t.pumpWidget(
        FarmApp(
          home: LiveFarm(
            api: api,
            interval: 20,
            save: (_) async {},
            disconnect: () async {},
            onInterval: (_) {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('A1Mini-2'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Зовнішня котушка'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      expect(find.text('333 Print · PETG · Чорний'), findsOneWidget);
      expect(find.text('Склад · 1840 г / 3000 г · 61%'), findsOneWidget);
      expect(find.text('PETG'), findsOneWidget);
      api.denyStock = true;
      await t.pump(const Duration(seconds: 31));
      await t.pumpAndSettle();
      expect(find.text('333 Print · PETG · Чорний'), findsNothing);
      expect(
        find.text('Немає доступу до складських прив’язок'),
        findsOneWidget,
      );
      expect(find.text('PETG'), findsOneWidget);
    },
  );
  testWidgets(
    'External slot mapping, unknown vs empty and telemetry fallback',
    (t) async {
      await t.pumpWidget(
        FarmApp(
          home: Scaffold(
            body: Column(
              children: [
                ...externalSlots(
                  [
                    {'id': 255, 'tray_type': 'ABS', 'remain': 74},
                    {'id': 254, 'tray_type': 'PLA', 'remain': 0},
                  ],
                  {
                    (255, 1): {
                      'spool': {
                        'material': 'ASA',
                        'weight_used': 1000,
                        'label_weight': 1000,
                      },
                    },
                    (1, 0): {
                      'spool': {'material': 'Wrong'},
                    },
                  },
                ),
                const FilamentSlot(tray: {'exists': false}, assignment: null),
                const FilamentSlot(
                  tray: {'state': 10, 'exists': true, 'remain': 0},
                  assignment: null,
                ),
                const FilamentSlot(
                  tray: {
                    'tray_sub_brands': '',
                    'tray_type': 'PETG',
                    'remain_g': 842,
                    'remain': 84,
                  },
                  assignment: null,
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Склад · 0 г / 1000 г · 0%'), findsOneWidget);
      expect(find.text('PLA'), findsOneWidget);
      expect(find.text('ASA'), findsOneWidget);
      expect(find.text('Wrong'), findsNothing);
      expect(find.textContaining('74%'), findsNothing);
      expect(find.text('Слот порожній'), findsOneWidget);
      expect(find.text('Немає даних'), findsOneWidget);
      expect(find.text('Принтер · 842 г · 84%'), findsOneWidget);
    },
  );
  test('Failures always need attention but can still be reviewed', () {
    final failed = {
      ...running,
      'state': 'FAILED',
      'awaiting_plate_clear': true,
    };
    expect(groupOf(failed), Group.attention);
    expect(canReview(failed), true);
    expect(canReview({...failed, 'connected': false}), false);
    expect(groupOf({...failed, 'state': 'FINISH'}), Group.ready);
    expect(
      groupOf({
        ...failed,
        'state': 'FINISH',
        'hms_errors': [{}],
      }),
      Group.attention,
    );
  });
  test('WebSocket keeps identity and drops stale covers on job change', () {
    final next = mergeStatus(running, {
      'id': 77,
      'name': 'other',
      'progress': 70,
    });
    expect(next['id'], 2);
    expect(next['progress'], 70);
    expect(sameJob(running, next), true);
    expect(
      mergeStatus(running, {'connector_identity': 'other', 'progress': 10}),
      running,
    );
    expect(
      mergeStatus(running, {'subtask_name': 'Other'})['current_archive_id'],
      null,
    );
    expect(hmsCode({'attr': 0x03008001, 'code': '0x0002000a'}), '0300000A');
  });
  test('Heating needs known hardware limits, a free bed and no faults', () {
    final idle = {...running, 'state': 'IDLE'};
    bool ok(Json p, int t) =>
        allowed(p, PrinterAction.heat, heater: 'bed', target: t);
    expect(ok(running, 60), false);
    expect(ok(idle, 60), true);
    expect(ok(idle, 0), true);
    expect(ok(idle, 81), false);
    expect(ok(idle, 19), false);
    expect(ok({...idle, 'temperature_limits': null}, 60), false);
    expect(ok({...idle, 'awaiting_plate_clear': true}, 60), false);
    expect(
      ok({
        ...idle,
        'hms_errors': [{}],
      }, 60),
      false,
    );
    expect(allowed(running, PrinterAction.resume), false);
    expect(allowed({...running, 'state': 'PAUSE'}, PrinterAction.resume), true);
  });
  test('Reject replaced printer, archive, closed order or changed plate before POST', () async {
    final api = Fake();
    addTearDown(api.close);
    final changed = isA<FarmError>().having((e) => e.status, 'status', 409);
    for (final patch in [
      {'connector_identity': 'other'},
      {'current_archive_id': 24},
      {'connected': false},
      {'state': 'IDLE'},
    ]) {
      api.row = {...running, ...patch};
      await expectLater(
        api.control(running, PrinterAction.stop, active: () => true),
        throwsA(changed),
      );
    }
    final done = {
      ...running,
      'state': 'FINISH',
      'awaiting_plate_clear': true,
      'repeat_available': true,
    };
    for (final open in [true, false]) {
      final held = WaitingPrint(
        archiveId: 104,
        gateToken: 'outdated',
        name: 'demo',
        quantity: 12,
        unchecked: true,
        orderOpen: open,
      );
      expect(held.repeatable, open);
      await expectLater(
        api.control(done, PrinterAction.repeat, active: () => true, held: held),
        throwsA(changed),
      );
    }
  });
  for (final done in [false, true]) {
    testWidgets(
      'Phone detail, queue, camera opt-in, cancel ${done ? "repeat" : "stop"}',
      (t) async {
        await t.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final api = Fake();
        addTearDown(api.close);
        if (done) {
          api.row = {
            ...running,
            'state': 'FINISH',
            'awaiting_plate_clear': true,
            'repeat_available': true,
          };
        }
        await t.pumpWidget(
          FarmApp(
            home: LiveFarm(
              api: api,
              interval: 20,
              save: (_) async {},
              disconnect: () async {},
              onInterval: (_) {},
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('A1Mini-2'));
        await t.pumpAndSettle();
        expect(find.text('Next 2'), findsOneWidget);
        expect(find.text('PETG'), findsOneWidget);
        expect(api.frames, 0);
        await t.tap(find.text(done ? 'Повторити' : 'Стоп'));
        await t.pumpAndSettle();
        if (done) {
          final button = find.widgetWithText(FilledButton, 'Повторити друк');
          expect(t.widget<FilledButton>(button).onPressed, isNull);
          await t.tap(find.byType(Checkbox));
          await t.pumpAndSettle();
          expect(t.widget<FilledButton>(button).onPressed, isNotNull);
        }
        await t.tap(find.text('Назад'));
        await t.pumpAndSettle();
        await t.tap(find.text('Камера'));
        await t.pumpAndSettle();
        expect(api.frames, 1);
        expect(find.text('Камера недоступна'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(find.text('Ферма'), findsOneWidget);
      },
    );
  }
}
