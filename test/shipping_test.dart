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
  Json get stock => {
    'recipient': {'name': 'Test'},
    'seen': {'issue_id': stale ? 9 : 0, 'write_off_id': 0},
    'lines': [line],
  };
  final writes = <Json>[];
  @override
  Future<dynamic> readPath(String path, {String? identity}) async {
    if (old) throw const FarmError('old', 404);
    if (path == 'projects/3') return order;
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
    if (path == 'nova-poshta/profiles') return {'profiles': []};
    if (path == 'stock-issues/packing/boxes') {
      return <Json>[
        {
          'name': 'Test',
          'length_mm': 410,
          'width_mm': 300,
          'height_mm': 280,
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

Future<void> _fill(WidgetTester t) async {
  Future<void> set(String label, String value) async {
    final field = find.widgetWithText(TextFormField, label);
    await t.ensureVisible(field);
    await t.enterText(field, value);
    await t.pumpAndSettle();
  }

  await set('${tr.parcelQuantity} / 20', '15');
  await set(tr.parcelCount, '5');
  await set(tr.parcelGross, '30000');
  await set(tr.parcelManual, '20450000000001');
  await t.tap(find.textContaining(tr.parcelConfirm));
  await t.pumpAndSettle();
  await t.tap(find.widgetWithText(FilledButton, tr.msgConfirm));
  await t.pumpAndSettle();
}

void main() {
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
