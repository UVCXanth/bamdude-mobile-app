import 'dart:async';

import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/shipping.dart';
import 'package:bamdude_mobile/language.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Farm extends Fake implements BamDude {
  @override
  String key = '';
  @override
  String? sessionId = 'session';
  final fresh = ValueNotifier(true);
  bool auto = false, old = false, lost = false, stale = false;
  final Json order = {'id': 3, 'code': 'OR-3', 'status': 'active'};
  final Json line = {'line_id': 5, 'held': 20, 'product_name': 'Gear'};
  int? target;
  int syncs = 0;
  bool refused = false, delaySync = false, drift = false, disconnected = false;
  void surplus() {
    order['drukarmy_request_id'] = 33;
    line.addAll({
      'product_id': 12,
      'mode': 'product',
      'ordered': 1400,
      'issued': 0,
      'can_receive': 1380,
      'over': 60,
      'can_assemble': 0,
    });
  }

  @override
  Future<dynamic> setOrderQuantity(
    int id,
    int row,
    int quantity,
    Active active,
  ) async {
    expect(active(), isTrue);
    expect((id, row, target), (3, 5, null));
    target = quantity;
    return order;
  }

  Json get stock => {
    'closes_to_stock': false,
    'recipient': {'name': 'Test'},
    'seen': {'issue_id': stale ? 9 : 0, 'write_off_id': 0},
    'lines': [
      if (target == null)
        line
      else
        <String, dynamic>{
          ...line,
          'ordered': target,
          'can_receive': target! - 20,
          'over': 1460 - target!,
          if (drift) 'issued': 1,
        },
    ],
  };
  final writes = <Json>[];
  int checks = 0;
  bool verified = false;
  @override
  Future<dynamic> recordParcelExpense(
    int issue,
    String operation,
    String? paid,
    bool Function() active,
  ) async {
    expect(active(), isTrue);
    expect(issue, 9);
    expect(operation, 'op');
    writes.add({'paid': paid});
    return {};
  }

  @override
  Future<dynamic> readPath(String path, {String? identity}) async {
    if (old) throw const FarmError('old', 404);
    if (path == 'projects/3') return order;
    if (path == 'drukarmy/orders/3') {
      return <String, dynamic>{
        'shipping': {'product_id': 12},
        'take': {'ours': 1400, 'reserved': 1500, 'correction': -100},
      };
    }
    if (path == 'projects/3/fulfilment') return stock;
    if (path == 'nova-poshta/origins') {
      return <String, dynamic>{
        'configured': auto,
        'origins': <Json>[
          if (auto) {'name': 'Depot'},
        ],
        'creation_enabled': auto,
      };
    }
    if (path == 'nova-poshta/profiles') {
      return {
        'profiles': <Json>[
          if (verified)
            {
              'name': 'Thermal',
              'rules': <Json>[
                {
                  'kind': 'nova_poshta',
                  'per_place': true,
                  'destination': 'win:synthetic',
                  'sheet': '101',
                  'copies': 1,
                },
              ],
            },
        ],
      };
    }
    if (verified && path == 'nova-poshta/issues/9') {
      return <String, dynamic>{
        'waybill': '20450000000001',
        'operation': 'op',
        'places': 2,
      };
    }
    if (path == 'nova-poshta/issues/9/tracking') {
      return <String, dynamic>{
        'tracking': <String, dynamic>{
          'status': 'In transit',
          'carrier_kopecks': 11955,
        },
        'sender_kopecks': 0,
        'estimated_uah': '110.00',
      };
    }
    if (path == 'nova-poshta/issues/9/markings') {
      return <Json>[
        for (int i = 0; i <= 2; i++) {'place': i},
      ];
    }
    if (path == 'stock-issues/packing/boxes') {
      return <Json>[
        for (final height in [280, 140])
          {
            'name': 'Test',
            'length_mm': 410,
            'width_mm': 300,
            'height_mm': height,
            'tare_g': 200,
          },
      ];
    }
    if (path.startsWith('stock-issues/?')) {
      return {
        'items': <Json>[
          {'id': 9, 'code': 'DN-9', 'project_id': 3, 'units': 15},
        ],
      };
    }
    if (path == 'stock-issues/9') {
      return <String, dynamic>{
        'id': 9,
        'code': 'DN-9',
        'project_id': 3,
        'units': 15,
        'waybill': '20450000000001',
      };
    }
    if (path == 'nova-poshta/issues/9') return null;
    throw StateError(path);
  }

  @override
  Future<dynamic> postPath(
    String path,
    Json body, {
    bool Function()? active,
  }) async {
    expect(active!(), isTrue);
    if (path == 'drukarmy/orders/3/read') {
      syncs++;
      final sending = delaySync && syncs == 2;
      return <String, dynamic>{
        'request_id': 33,
        'mine': true,
        'sync_held': false,
        'shipping': {'product_id': 12},
        'take': <String, dynamic>{
          'take_id': 100,
          'state': 'accepted',
          'connected': !disconnected,
          'read_at': 'read-$syncs',
          'shipped': 100,
          'correction': -100,
          'reserved': refused || sending ? 1500 : (target ?? 1400) + 100,
          'ours': target ?? 1400,
          'sending': sending ? target! + 100 : null,
        },
      };
    }
    if (path == 'nova-poshta/key/check') {
      checks++;
      expect(body, isEmpty);
      return {'status': 'ok', 'senders': 1};
    }
    if (path == 'nova-poshta/directory') {
      final kind = body['kind'] as String;
      return <Json>[
        {'ref': 'ref-$kind', 'name': 'Test $kind'},
      ];
    }
    if (path == 'nova-poshta/quote') {
      expect(body['origin'], 'Depot');
      return <String, dynamic>{
        'cost_uah': '45.20',
        'issues': [],
        'declared_uah': 50,
        'payer': 'Sender',
      };
    }
    expect(path, 'projects/3/fulfilment');
    writes.add(body);
    if (lost) throw TimeoutException('offline');
    return <String, dynamic>{'issue_id': 9, 'issue_code': 'DN-9'};
  }
}

Future<void> _open(WidgetTester t, _Farm farm) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await t.pumpWidget(
    FarmApp(
      home: Shipment(
        api: farm,
        fresh: farm.fresh,
        order: farm.order,
        state: farm.stock,
        line: farm.line,
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _fill(
  WidgetTester t, {
  int limit = 20,
  int units = 15,
  String? expectedBox,
}) async {
  Future<void> set(String label, String value) async {
    final field = find.widgetWithText(TextFormField, label);
    await t.ensureVisible(field);
    await t.enterText(field, value);
    await t.pumpAndSettle();
  }

  await set('${tr.parcelQuantity} / $limit', '$units');
  await set(tr.parcelCount, '5');
  await set(tr.parcelGross, '30000');
  await set(tr.parcelManual, '20450000000001');
  await t.tap(find.textContaining(tr.parcelConfirm));
  await t.pumpAndSettle();
  if (expectedBox != null) {
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining(expectedBox),
      ),
      findsOneWidget,
    );
  }
  if (units == 1440) {
    expect(find.textContaining('1400 → 1440 (+40)'), findsWidgets);
  }
  await t.tap(find.widgetWithText(FilledButton, tr.msgConfirm));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'same-name box presets show dimensions before picking and keep the chosen height',
    (t) async {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = _Farm();
      await _open(t, api);
      final tall = find.text(tr.parcelBoxSize('410 × 300 × 280'));
      final low = find.text(tr.parcelBoxSize('410 × 300 × 140'));
      await t.ensureVisible(tall);
      await t.tap(tall);
      await t.pumpAndSettle();
      expect(tall.hitTestable(), findsOneWidget);
      expect(low.hitTestable(), findsOneWidget);
      expect(find.text(tr.parcelOwn).hitTestable(), findsOneWidget);
      await t.tap(low.hitTestable());
      await t.pumpAndSettle();
      expect(low, findsOneWidget);
      expect(tall, findsNothing);
      await _fill(t, expectedBox: tr.parcelBoxSize('410 × 300 × 140'));
      final group = api.writes.single['packing']['groups'].single;
      expect(group['name'], 'Test');
      expect(group['height_mm'], 140);
      expect(group['count'], 5);
    },
  );
  test(
    'actual surplus respects earlier issues and excludes unassembled kits',
    () {
      final line = (_Farm()..surplus()).line
        ..addAll({'issued': 400, 'can_receive': 980});
      expect(issueLimit(line), 1060);
      expect(() => issueLine(line, null, 1061), throwsRangeError);
      expect(issueLimit({...line, 'can_assemble': 1}), 1000);
      expect(issueLimit({...line, 'mode': 'parts'}), 1000);
      expect(issueLimit({...line, 'over': null}), 1000);
    },
  );
  for (final scenario in [
    'confirmed',
    'deferred',
    'cancelled',
    'refused',
    'drift',
    'disconnected',
    'within plan',
  ]) {
    testWidgets('shipment with printed surplus - $scenario', (t) async {
      final api = _Farm()
        ..surplus()
        ..delaySync = ['deferred', 'cancelled'].contains(scenario)
        ..refused = scenario == 'refused'
        ..drift = scenario == 'drift'
        ..disconnected = scenario == 'disconnected';
      await _open(t, api);
      final normal = scenario == 'within plan';
      await _fill(t, limit: 1460, units: normal ? 1400 : 1440);
      if (api.delaySync) {
        expect(api.writes, isEmpty);
        expect(api.syncs, 2);
        if (scenario == 'cancelled') await t.tap(find.text(tr.issueStop));
        await t.pump(const Duration(seconds: 62));
        await t.pumpAndSettle();
      }
      expect(api.target, normal || api.disconnected ? null : 1440);
      if (normal || ['confirmed', 'deferred'].contains(scenario)) {
        expect(api.writes.single['lines'], [
          {
            'line_id': 5,
            'receive': normal ? 1380 : 1420,
            'issue': normal ? 1400 : 1440,
          },
        ]);
        expect(
          api.syncs,
          normal
              ? 0
              : api.delaySync
              ? 3
              : 2,
        );
      } else {
        expect(api.writes, isEmpty);
        expect(
          find.textContaining(
            api.disconnected ? tr.issuePending : tr.issueCheckPlan,
          ),
          findsOneWidget,
        );
      }
    });
  }
  testWidgets('check the saved key on demand without booking', (t) async {
    final api = _Farm()..auto = true;
    await _open(t, api);
    expect(api.checks, 0);
    final check = find.text(tr.parcelCheckKey);
    await t.scrollUntilVisible(
      check,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(t.element(check), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(check);
    await t.pumpAndSettle();
    expect(api.checks, 1);
    expect(find.textContaining(tr.parcelKeyOk), findsOneWidget);
    expect(api.writes, isEmpty);
  });
  testWidgets(
    'default print profile, two parcel pages plus PDF, confirmed expense',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final api = _Farm()..verified = true;
      await t.pumpWidget(
        FarmApp(
          home: Dispatches(
            api: api,
            fresh: api.fresh,
            order: api.order,
            issue: 9,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('119.55'), findsOneWidget);
      expect(find.text('0.00'), findsOneWidget);
      final payment = find.widgetWithText(TextFormField, tr.parcelPaid);
      await t.ensureVisible(payment);
      await t.enterText(payment, '12,50');
      await t.pumpAndSettle();
      expect(api.writes, isEmpty);
      await t.ensureVisible(find.text(tr.parcelSaveCost));
      await t.tap(find.text(tr.parcelSaveCost));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, tr.msgConfirm));
      await t.pumpAndSettle();
      expect(api.writes.single['paid'], '12.50');
      final count = find.textContaining('2/2');
      await t.scrollUntilVisible(
        count,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(count, findsOneWidget);
      expect(find.textContaining('win:synthetic'), findsNothing);
      expect(find.textContaining('Thermal'), findsWidgets);
      expect(api.writes, hasLength(1));
    },
  );
  testWidgets('older server keeps the new shipment action unavailable', (
    t,
  ) async {
    final api = _Farm()..old = true;
    await _open(t, api);
    expect(find.text(tr.parcelUnsupported), findsOneWidget);
    expect(api.writes, isEmpty);
  });
  testWidgets(
    'dispatch notes reopen from a different session without a second issue',
    (t) async {
      final api = _Farm()..sessionId = 'second';
      await t.pumpWidget(
        FarmApp(
          home: Dispatches(api: api, fresh: api.fresh, order: api.order),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.textContaining('DN-9'));
      await t.pumpAndSettle();
      expect(find.textContaining('20450000000001'), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );
  for (final lost in [false, true]) {
    testWidgets('one partial issue with five boxes, lost response = $lost', (
      t,
    ) async {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = _Farm()..lost = lost;
      await _open(t, api);
      await _fill(t);
      final body = api.writes.single;
      expect(body['lines'], [
        {'line_id': 5, 'issue': 15},
      ]);
      expect(body['seen'], {'issue_id': 0, 'write_off_id': 0});
      expect(body.containsKey('create_waybill'), isFalse);
      expect(body['packing']['groups'].single['count'], 5);
      expect(body['packing']['groups'].single['gross_g'], 30000);
      expect(find.textContaining('DN-9'), findsWidgets);
      if (lost) {
        expect(find.text(tr.parcelCheck), findsWidgets);
        await t.tap(find.byIcon(Icons.refresh));
        await t.pumpAndSettle();
        expect(api.writes, hasLength(1));
      }
    });
  }
  testWidgets('route, selected contact and price travel with one issue', (
    t,
  ) async {
    t.view.physicalSize = const Size(1050, 1950);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = _Farm()..auto = true;
    api.line.addAll({'held': 0, 'can_receive': 20});
    await _open(t, api);
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await t.enterText(
      find.widgetWithText(TextFormField, tr.parcelGross),
      '2000',
    );
    await tap(find.text(tr.parcelCreate));
    for (final e in {
      tr.parcelCity: 'cities',
      tr.parcelBranch: 'branches',
      tr.parcelRecipient: 'recipients',
      tr.parcelContact: 'contacts',
    }.entries) {
      await tap(find.text(e.key));
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'test',
      );
      await t.pumpAndSettle();
      await tap(find.widgetWithText(FilledButton, tr.parcelLookup));
      await tap(find.text('Test ${e.value}'));
    }
    await t.enterText(
      find.widgetWithText(TextFormField, tr.parcelDescription),
      'Sample',
    );
    await tap(find.widgetWithText(OutlinedButton, tr.parcelQuote));
    expect(find.textContaining('45.20'), findsOneWidget);
    await tap(find.textContaining(tr.parcelConfirm));
    await tap(find.widgetWithText(FilledButton, tr.msgConfirm));
    final booking = api.writes.single['create_waybill'];
    expect(api.writes.single['lines'], [
      {'line_id': 5, 'receive': 20, 'issue': 20},
    ]);
    expect(booking['expected_uah'], '45.20');
    expect(booking['contact'], 'ref-contacts');
    expect(booking['route']['branch'], 'ref-branches');
    expect(booking['route']['packing'], api.writes.single['packing']);
    expect(booking['operation'], hasLength(36));
  });
  testWidgets('changed document prevents a duplicate issue', (t) async {
    final api = _Farm();
    await _open(t, api);
    api.stale = true;
    await _fill(t);
    expect(api.writes, isEmpty);
  });
}
