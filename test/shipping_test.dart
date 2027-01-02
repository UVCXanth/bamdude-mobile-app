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
  bool privateAvailable = false;
  bool auto = false, old = false, lost = false, stale = false;
  final Json order = {'id': 3, 'code': 'OR-3', 'status': 'active'};
  final Json line = {'line_id': 5, 'held': 20, 'product_name': 'Gear'};
  int? target;
  Json? da;
  final reads = <String>[];
  final directory = <Json>[];
  final quotes = <Json>[];
  Future<List<Json>> Function(Json)? matching;
  Future<Json> Function(Json)? pricing;
  Future<Json?> Function()? recipient;
  void example({bool held = false, String? code = 'PART-2'}) {
    auto = true;
    order['drukarmy_request_id'] = 33;
    line['product_id'] = 12;
    da = {
      'line_id': 5,
      'request_id': 33,
      'sync_held': held,
      'shipping': <String, dynamic>{'product_id': 12, 'product_code': code},
      'take': <String, dynamic>{'ours': 20, 'reserved': 20, 'correction': 0},
    };
    recipient = () async => {
      'name': 'Test recipients',
      'phone': '000 000 00 00',
      'delivery_details': 'Example branch',
      'rest': 'Test note',
    };
  }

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
    'recipient': {'name': 'Test', 'phone': '+380000000000'},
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
  bool npRefused = false;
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
    if (path.startsWith('drukarmy/orders/3/recipient')) {
      reads.add(path);
      return recipient?.call();
    }
    if (path == 'drukarmy/orders/3') {
      if (da != null) return da;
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
          if (auto) {'name': 'Depot', 'declared_uah': 500},
        ],
        'creation_enabled': auto,
        if (privateAvailable) 'private_recipient_enabled': true,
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
    if (path == 'label-devices') {
      return <Json>[
        for (final enabled in [true, false])
          {
            'enabled': enabled,
            'name': enabled ? 'Queue 1' : 'Queue 2',
            'driver': 'windows-queue',
            'protocol_version': 2,
            'last_seen_at': DateTime.now().toUtc().toIso8601String(),
            'installation_id': 'win:example',
            'transport': 'windows',
            'printer_reachable': true,
            'cassette_barcode': '101',
          },
      ];
    }
    if (npRefused && path == 'nova-poshta/issues/9') {
      return <String, dynamic>{
        'operation': 'op',
        'refused': true,
        'can_retry': true,
        'places': 2,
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
        'waybill': npRefused ? null : '20450000000001',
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
      directory.add(body);
      if (matching != null) return matching!(body);
      final kind = body['kind'] as String;
      return <Json>[
        {
          'ref': 'ref-$kind',
          'name': 'Test $kind',
          if (kind == 'contacts') 'phone': '380000000000',
          if (kind == 'branches') 'city': body['parent'],
        },
      ];
    }
    if (path == 'nova-poshta/quote') {
      quotes.add(body);
      if (pricing != null) return pricing!(body);
      expect(body['origin'], 'Depot');
      return <String, dynamic>{
        'cost_uah': '45.20',
        'issues': [],
        'declared_uah': body['declared_uah'],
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
    if (field.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        field,
        label.startsWith(tr.parcelQuantity) ? -170 : 170,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await t.ensureVisible(field);
    await t.enterText(field, value);
    await t.pumpAndSettle();
  }

  await set('${tr.parcelQuantity} / $limit', '$units');
  await set(tr.parcelCount, '5');
  await set(tr.parcelGross, '30');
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
  test('centimetres and kilograms become exact integers without rounding', () {
    expect(parcelMillimetres('0,1'), 1);
    expect(parcelMillimetres('41.7'), 417);
    expect(parcelMillimetres('120'), 1200);
    expect(parcelGrams('0.001'), 1);
    expect(parcelGrams('30,005'), 30005);
    expect(parcelGrams('1.2'), 1200);
    expect(parcelGrams('2'), 2000);
    for (final bad in [
      '',
      '-1',
      '1e3',
      '1..2',
      '2,',
      '0.1234',
      'NaN',
      '0xFF',
    ]) {
      expect(parcelGrams(bad), isNull);
      expect(parcelMillimetres(bad), isNull);
    }
    expect(parcelMillimetres('5,25'), isNull);
  });

  void room(WidgetTester t) {
    t.view.physicalSize = const Size(1050, 2250);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  Finder field(String name) => find.widgetWithText(TextFormField, name);
  String value(WidgetTester t, String name) => t
      .widget<EditableText>(
        find.descendant(of: field(name), matching: find.byType(EditableText)),
      )
      .controller
      .text;
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('custom box sends exact mm and grams with zero tare', (t) async {
    room(t);
    final api = _Farm();
    await _open(t, api);
    await tap(t, find.text(tr.parcelBoxSize('41 × 30 × 28')));
    await tap(t, find.text(tr.parcelOwn).hitTestable());
    await t.enterText(field(tr.parcelName), 'Sample box');
    for (final e in {'L': '41,2', 'W': '33.3', 'H': '22'}.entries) {
      await t.enterText(field(e.key), e.value);
    }
    await t.enterText(field(tr.parcelGross), '3.0005');
    await t.pumpAndSettle();
    expect(find.text(tr.parcelKgHint), findsOneWidget);
    await t.enterText(field(tr.parcelGross), '3,005');
    await t.enterText(field(tr.parcelManual), '20450000000001');
    await t.pumpAndSettle();
    await tap(t, find.textContaining(tr.parcelConfirm));
    final separator = tr.localeName == 'uk' ? ',' : '.';
    expect(
      find.textContaining('3${separator}005 ${tr.parcelKg}'),
      findsOneWidget,
    );
    await tap(t, find.widgetWithText(FilledButton, tr.msgConfirm));
    final box = api.writes.single['packing']['groups'].single;
    expect(box['name'], 'Sample box');
    expect(
      [
        box['length_mm'],
        box['width_mm'],
        box['height_mm'],
        box['gross_g'],
        box['tare_g'],
      ],
      [412, 333, 220, 3005, 0],
    );
  });

  testWidgets(
    'DrukArmy heading follows partial quantities until a manual edit',
    (t) async {
      room(t);
      final api = _Farm()..example();
      await _open(t, api);
      expect(api.reads, ['drukarmy/orders/3/recipient']);
      expect(value(t, tr.parcelFullName), 'Test recipients');
      expect(value(t, tr.parcelAddress), 'Example branch');
      expect(find.textContaining('Test note'), findsOneWidget);
      await tap(t, find.text(tr.parcelCreate));
      expect(value(t, tr.parcelDescription), 'Пластик 33 PART-2 20шт');
      await t.enterText(field(tr.parcelCount), '5');
      await t.enterText(field('${tr.parcelQuantity} / 20'), '9');
      await t.pumpAndSettle();
      expect(value(t, tr.parcelDescription), 'Пластик 33 PART-2 9шт');
      await t.enterText(field(tr.parcelDescription), 'Own description');
      await t.enterText(field('${tr.parcelQuantity} / 20'), '8');
      await t.pumpAndSettle();
      expect(value(t, tr.parcelDescription), 'Own description');
      expect(api.directory.first['query'], 'Test recipients');
      expect(api.directory.last['parent'], 'ref-recipients');
      expect(find.textContaining('Test contacts'), findsOneWidget);
      await tap(t, find.textContaining('Test recipients').last);
      final search = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(EditableText),
      );
      expect(t.widget<EditableText>(search).controller.text, 'Test recipients');
      expect(api.directory, hasLength(2));
      expect(find.text(tr.parcelNameMatch), findsOneWidget);
      await tap(t, find.widgetWithText(ListTile, 'Test recipients'));
      await tap(t, find.textContaining('Test contacts'));
      expect(find.textContaining(tr.parcelPhoneMatch), findsOneWidget);
      await tap(t, find.text('Test contacts'));
      expect(api.writes, isEmpty);
      await t.enterText(field(tr.parcelFullName), 'Changed');
      await t.pumpAndSettle();
      expect(find.text(tr.parcelRecipient), findsOneWidget);
      expect(find.textContaining('Test contacts'), findsNothing);
    },
  );

  const shipmentAddress =
      'місто Прикладове, Уявна область, Відділення №12: тест';
  _Farm bookable({bool structured = true, String? localCode}) {
    final api = _Farm()..example(code: localCode);
    api.recipient = () async => {
      'request_id': 33,
      'product_code': 'PART-2',
      'name': 'Test recipients',
      'phone': '0000000000',
      'delivery_details': structured ? 'Alternate details' : shipmentAddress,
      if (structured) ...{
        'locality': 'місто Прикладове',
        'region': 'Уявна область',
        'np_branch': 'Відділення №12: тест',
      },
    };
    api.matching = (q) async => switch (q['kind']) {
      'cities' => [
        {'ref': 'wrong-kind', 'name': 'Прикладове, Уявна, село'},
        {'ref': 'wrong-region', 'name': 'Прикладове, Інша, місто'},
        {'ref': 'city', 'name': 'Прикладове, Уявна, м.'},
      ],
      'branches' => [
        {'ref': 'other-number', 'city': 'city', 'name': 'Відділення №123'},
        {'ref': 'locker', 'city': 'city', 'name': 'Поштомат №12'},
        {'ref': 'point', 'city': 'city', 'name': 'Відділення №12: тест'},
      ],
      'recipients' => [
        {'ref': 'person', 'name': 'Test Recipients'},
        {'ref': 'different', 'name': 'Test Recipients Two'},
      ],
      'contacts' => [
        {'ref': 'missing', 'name': 'Contact'},
        {'ref': 'number', 'name': 'Matching contact', 'phone': '380000000000'},
      ],
      _ => throw StateError('unexpected directory'),
    };
    return api;
  }

  testWidgets('private recipient is only sent on explicit confirmation', (
    t,
  ) async {
    room(t);
    final api = bookable()..privateAvailable = true;
    await _open(t, api);
    await t.enterText(field(tr.parcelGross), '2.5');
    await tap(t, find.text(tr.parcelCreate));
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    // A different surname with the same phone is not a match.
    await tap(t, find.text(tr.parcelPrivateAdd));
    expect(find.text(tr.parcelPrivateName), findsWidgets);
    await t.enterText(field(tr.parcelFullName), 'Приклад Тест');
    await t.pumpAndSettle();
    expect(
      t
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, tr.parcelPrivateAdd),
          )
          .value,
      false,
    );
    await tap(t, find.text(tr.parcelPrivateAdd));
    expect(find.text(tr.parcelPrivateName), findsNothing);
    expect(api.quotes.last['branch'], 'point');
    await tap(t, find.textContaining(tr.parcelConfirm));
    expect(api.writes, isEmpty);
    expect(find.textContaining(tr.parcelPrivateNote), findsWidgets);
    await tap(t, find.widgetWithText(FilledButton, tr.msgConfirm));
    final sent = api.writes.single;
    expect(sent['recipient']['name'], 'Приклад Тест');
    final booking = sent['create_waybill'] as Json;
    expect(booking['private_recipient'], true);
    expect(booking.containsKey('recipient'), false);
    expect(booking.containsKey('contact'), false);
    expect(booking['route']['branch'], 'point');
  });

  testWidgets(
    'three one-off boxes use one name throughout, with separate photo guidance',
    (t) async {
      room(t);
      final api = bookable();
      api.da!['photos'] = <Json>[];
      await _open(t, api);
      await tap(t, find.text(tr.parcelBoxSize('41 × 30 × 28')));
      await tap(t, find.text(tr.parcelOwn).hitTestable());
      final generated = tr.parcelDefaultBox('1');
      expect(value(t, tr.parcelName), generated);
      await t.enterText(field(tr.parcelName), '');
      await t.enterText(field(tr.parcelCount), '3');
      await tap(t, find.text(tr.parcelCreate));
      final needWeight = tr.parcelGroupProblem('1', tr.parcelNeedGross);
      expect(find.text(needWeight), findsNWidgets(2));
      expect(api.quotes, isEmpty);
      await t.enterText(field(tr.parcelGross), '2,5');
      await t.pump(const Duration(milliseconds: 700));
      await t.pumpAndSettle();
      expect(find.text(needWeight), findsNothing);
      expect(api.quotes.single['declared_uah'], 500);
      expect(api.quotes.single['packing']['groups'].single['name'], generated);
      await tap(t, find.text(tr.parcelReport));
      expect(find.text(tr.parcelNeedPhoto), findsOneWidget);
      expect(api.writes, isEmpty);
      await tap(t, find.text(tr.parcelReport));
      expect(find.text(tr.parcelNeedPhoto), findsNothing);
      await tap(t, find.textContaining(tr.parcelConfirm));
      expect(find.textContaining(generated), findsWidgets);
      await tap(t, find.widgetWithText(FilledButton, tr.msgConfirm));
      final sent = api.writes.single;
      expect(sent['packing'], api.quotes.single['packing']);
      expect(sent['create_waybill']['route']['packing'], sent['packing']);
      expect(sent['create_waybill']['route']['declared_uah'], 500);
      expect(sent['packing']['groups'].single['count'], 3);
    },
  );

  testWidgets(
    'saved box needs a name and a second group identifies its missing size',
    (t) async {
      room(t);
      final api = _Farm();
      await _open(t, api);
      await tap(t, find.text(tr.parcelBoxSize('41 × 30 × 28')));
      await tap(t, find.text(tr.parcelOwn).hitTestable());
      await t.enterText(field(tr.parcelName), '  ');
      await t.enterText(field(tr.parcelGross), '1');
      await tap(t, find.text(tr.parcelRemember));
      expect(
        find.text(tr.parcelGroupProblem('1', tr.parcelNeedName)),
        findsOneWidget,
      );
      await t.enterText(field(tr.parcelName), tr.parcelDefaultBox('1'));
      await tap(t, find.text(tr.parcelAdd));
      expect(find.text(tr.parcelDefaultBox('2')), findsOneWidget);
      expect(
        find.text(tr.parcelGroupProblem('2', tr.parcelNeedSize('L'))),
        findsOneWidget,
      );
      expect(api.writes, isEmpty);
    },
  );

  testWidgets('narrow screen keeps the missing field above the review button', (
    t,
  ) async {
    room(t);
    t.view.physicalSize = const Size(393, 852);
    final api = _Farm();
    await _open(t, api);
    final hint = find.text(tr.parcelGroupProblem('1', tr.parcelNeedGross));
    final button = find.textContaining(tr.parcelConfirm);
    expect(hint, findsOneWidget);
    expect(t.getBottomLeft(hint).dy, lessThan(t.getTopLeft(button).dy));
    expect(t.getBottomLeft(button).dy, lessThan(852));
    expect(t.takeException(), isNull);
  });

  for (final structured in [true, false]) {
    testWidgets('automatic exact shipment, structured address = $structured', (
      t,
    ) async {
      room(t);
      final api = bookable(structured: structured);
      await _open(t, api);
      expect(api.directory, isEmpty);
      await t.enterText(field(tr.parcelGross), '2,5');
      await tap(t, find.text(tr.parcelCreate));
      expect(t.testTextInput.isVisible, isFalse);
      expect(value(t, tr.parcelMethod), tr.parcelNp);
      expect(value(t, tr.parcelDescription), 'Пластик 33 PART-2 20шт');
      expect(api.directory, hasLength(4));
      Json call(String kind) =>
          api.directory.singleWhere((q) => q['kind'] == kind);
      expect(call('cities')['query'], 'Прикладове');
      expect(call('branches')['parent'], 'city');
      expect(call('branches')['query'], '12');
      expect(call('contacts')['parent'], 'person');
      final quoted = api.quotes.length;
      expect(quoted, lessThanOrEqualTo(1));
      await t.enterText(field('${tr.parcelQuantity} / 20'), '8');
      await t.pump(const Duration(milliseconds: 50));
      await t.enterText(field(tr.parcelGross), '2.6');
      await t.pump(const Duration(milliseconds: 700));
      await t.pumpAndSettle();
      expect(api.quotes, hasLength(quoted + 1));
      expect(api.quotes.last['branch'], 'point');
      expect(api.quotes.last['units'], 8);
      expect(value(t, tr.parcelDescription), 'Пластик 33 PART-2 8шт');
      expect(find.textContaining('45.20'), findsOneWidget);
      expect(api.writes, isEmpty);
      await tap(t, find.textContaining(tr.parcelConfirm));
      expect(find.textContaining('Пластик 33 PART-2 8шт'), findsWidgets);
      await tap(t, find.widgetWithText(FilledButton, tr.msgConfirm));
      final sent = api.writes.single;
      expect(sent['create_waybill'].containsKey('private_recipient'), false);
      expect(sent['create_waybill']['contact'], 'number');
      expect(sent['create_waybill']['recipient'], 'person');
      expect(
        sent['recipient'].keys,
        unorderedEquals([
          'name',
          'phone',
          'delivery_method',
          'delivery_details',
        ]),
      );
    });
  }

  testWidgets('full pages and ambiguous matches wait for a selection', (
    t,
  ) async {
    room(t);
    final api = bookable();
    final previous = api.matching!;
    api.matching = (body) async {
      if (body['kind'] == 'cities' && body['page'] == 1) {
        return [
          {'ref': 'city', 'name': 'Прикладове, Уявна, м.'},
          for (int i = 1; i < 50; i++) {'ref': 'other$i', 'name': 'Other $i'},
        ];
      }
      if (body['kind'] == 'cities') {
        return [
          {'ref': 'city', 'name': 'Other city'},
        ];
      }
      if (body['kind'] == 'recipients') {
        return [
          {'ref': 'one', 'name': 'Test recipients'},
          {'ref': 'two', 'name': 'Test recipients'},
        ];
      }
      return previous(body);
    };
    await _open(t, api);
    await tap(t, find.text(tr.parcelCreate));
    expect(api.directory, hasLength(2));
    expect(find.text(tr.parcelMoreChoices), findsOneWidget);
    expect(find.text(tr.parcelPickManually), findsOneWidget);
    await tap(t, find.text(tr.parcelCity));
    await tap(t, find.byIcon(Icons.chevron_right));
    expect(api.directory.last['page'], 2);
    await tap(t, find.text('Other city'));
    expect(api.directory.last['kind'], 'branches');
    expect(find.textContaining('Other city'), findsOneWidget);
    expect(api.writes, isEmpty);
  });

  testWidgets(
    'changing one shipment total invalidates the price and shows carrier limits',
    (t) async {
      room(t);
      final api = bookable();
      await _open(t, api);
      await t.enterText(field(tr.parcelGross), '1');
      await tap(t, find.text(tr.parcelCreate));
      await t.pump(const Duration(milliseconds: 800));
      await t.pumpAndSettle();
      expect(api.quotes.last['declared_uah'], 500);
      await t.enterText(field(tr.parcelNPValueInput), '');
      await t.pumpAndSettle();
      expect(find.textContaining('45.20'), findsNothing);
      expect(find.text(tr.parcelNPInvalidValue), findsWidgets);
      api.pricing = (b) async => {
        'declared_uah': b['declared_uah'],
        'cost_uah': null,
        'payer': 'Sender',
        'issues': ['RateLimited'],
      };
      await t.enterText(field(tr.parcelNPValueInput), '650');
      await t.pump(const Duration(milliseconds: 800));
      await t.pumpAndSettle();
      expect(api.quotes.last['declared_uah'], 650);
      expect(find.textContaining(tr.parcelNPRateLimited), findsWidgets);
      expect(find.textContaining('— ₴'), findsNothing);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets('stale suggestions and quotes never override manual changes', (
    t,
  ) async {
    room(t);
    final api = bookable();
    final load = Completer<List<Json>>();
    final previous = api.matching!;
    api.matching = (q) => q['kind'] == 'recipients' ? load.future : previous(q);
    final cost = Completer<Json>();
    api.pricing = (_) => cost.future;
    await _open(t, api);
    await t.enterText(field(tr.parcelGross), '1');
    await t.ensureVisible(find.text(tr.parcelCreate));
    await t.tap(find.text(tr.parcelCreate));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
    await t.enterText(field(tr.parcelFullName), 'Changed');
    await t.enterText(field(tr.parcelAddress), 'Manual');
    load.complete([
      {'ref': 'late', 'name': 'Test recipients'},
    ]);
    cost.complete({'cost_uah': '111.99', 'issues': []});
    await t.pumpAndSettle();
    expect(api.quotes, hasLength(1));
    expect(find.textContaining('111.99'), findsNothing);
    expect(find.text(tr.parcelCity), findsOneWidget);
    expect(find.text(tr.parcelRecipient), findsOneWidget);
    expect(api.directory.where((r) => r['kind'] == 'contacts'), isEmpty);
    expect(api.writes, isEmpty);
  });
  testWidgets('lookup failure allows manual search, entry fetches on open', (
    t,
  ) async {
    room(t);
    final api = bookable(localCode: 'OTHER');
    final previous = api.matching!;
    api.matching = (q) async {
      if (q['kind'] == 'cities' && api.directory.length == 1) {
        throw TimeoutException('offline');
      }
      return previous(q);
    };
    await _open(t, api);
    await t.enterText(field(tr.parcelMethod), 'Нова пошта');
    await tap(t, find.text(tr.parcelCreate));
    expect(value(t, tr.parcelMethod), 'Нова пошта');
    expect(value(t, tr.parcelDescription), isEmpty);
    expect(find.text(tr.parcelLookupFailed), findsOneWidget);
    await tap(t, find.text(tr.parcelCity));
    expect(api.directory.last['query'], 'Прикладове');
    expect(find.text(tr.parcelLocationMatch), findsOneWidget);
    await tap(t, find.text('Прикладове, Уявна, м.'));
    expect(api.directory.last['parent'], 'city');
    expect(api.writes, isEmpty);
  });
  testWidgets('another request cannot provide product or directory hints', (
    t,
  ) async {
    room(t);
    final api = bookable();
    api.recipient = () async => {
      'request_id': 34,
      'product_code': 'OTHER',
      'name': 'Others',
      'locality': 'місто Прикладове',
    };
    await _open(t, api);
    await tap(t, find.text(tr.parcelCreate));
    expect(api.directory, isEmpty);
    expect(value(t, tr.parcelDescription), isEmpty);
    expect(value(t, tr.parcelFullName), isEmpty);
  });
  testWidgets(
    'a late match does not overwrite edits or select a phone mismatch',
    (t) async {
      room(t);
      final api = bookable();
      final answer = Completer<Json?>();
      api.recipient = () => answer.future;
      final previous = api.matching!;
      api.matching = (q) async => q['kind'] == 'contacts'
          ? [
              {'ref': 'wrong', 'name': 'Wrong', 'phone': '380000000001'},
            ]
          : await previous(q);
      // A sync hold lets the operator edit the form before asking DrukArmy.
      api.da!['sync_held'] = true;
      await _open(t, api);
      await tap(t, find.text(tr.parcelCreate));
      await t.enterText(field(tr.parcelDescription), 'Custom heading');
      await t.ensureVisible(find.text(tr.parcelFromDa));
      await t.tap(find.text(tr.parcelFromDa));
      await t.pump();
      await t.enterText(field(tr.parcelAddress), 'Manual');
      answer.complete({
        'request_id': 33,
        'product_code': 'PART-2',
        'locality': 'місто Прикладове',
        'region': 'Уявна область',
        'np_branch': 'Відділення №12',
        'name': 'Test recipients',
        'phone': '0000000000',
      });
      await t.pumpAndSettle();
      expect(value(t, tr.parcelAddress), 'Manual');
      expect(value(t, tr.parcelDescription), 'Custom heading');
      expect(api.directory.map((q) => q['kind']), ['recipients', 'contacts']);
      expect(find.text(tr.parcelContact), findsOneWidget);
      expect(find.text(tr.parcelPickManually), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets('held lookup waits for a press and keeps manual changes', (
    t,
  ) async {
    room(t);
    final api = _Farm()..example(held: true);
    await _open(t, api);
    expect(api.reads, isEmpty);
    expect(value(t, tr.parcelFullName), isEmpty);
    await t.enterText(field(tr.parcelFullName), 'Operator entry');
    await tap(t, find.text(tr.parcelFromDa));
    expect(api.reads, ['drukarmy/orders/3/recipient?pressed=true']);
    expect(value(t, tr.parcelFullName), 'Operator entry');
    await _fill(t);
    final recipient = api.writes.single['recipient'];
    expect(recipient['name'], 'Operator entry');
    expect(recipient['phone'], '380000000000');
    expect(recipient['delivery_details'], 'Example branch');
    expect(recipient.containsKey('rest'), isFalse);
    expect(api.stock['recipient']['name'], 'Test');
  });

  for (final scenario in [
    'no code',
    'other product',
    'other request',
    'forbidden',
  ]) {
    testWidgets('no invented data: $scenario', (t) async {
      room(t);
      final api = _Farm()
        ..example(code: scenario == 'no code' ? null : 'PART-2');
      if (scenario == 'other product') api.da!['shipping']['product_id'] = 14;
      if (scenario == 'other request') api.da!['request_id'] = 34;
      if (scenario == 'forbidden') api.da!['shipping'] = null;
      api.recipient = () async => throw const FarmError('private message', 403);
      await _open(t, api);
      expect(api.reads.length, scenario == 'no code' ? 1 : 0);
      expect(find.textContaining('private message'), findsNothing);
      expect(value(t, tr.parcelFullName), isEmpty);
      expect(value(t, tr.parcelPhone), isEmpty);
      await tap(t, find.text(tr.parcelCreate));
      expect(value(t, tr.parcelDescription), isEmpty);
    });
  }

  testWidgets(
    'same-name box presets show dimensions before picking and keep the chosen height',
    (t) async {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = _Farm();
      await _open(t, api);
      final tall = find.text(tr.parcelBoxSize('41 × 30 × 28'));
      final low = find.text(tr.parcelBoxSize('41 × 30 × 14'));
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
      await _fill(t, expectedBox: tr.parcelBoxSize('41 × 30 × 14'));
      final group = api.writes.single['packing']['groups'].single;
      expect(group['name'], 'Test');
      expect(group['height_mm'], 140);
      expect(group['tare_g'], 200);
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
      expect(find.textContaining('Queue 1'), findsOneWidget);
      expect(find.textContaining('Queue 2'), findsNothing);
      expect(find.text(tr.parcelRetryNp), findsNothing);
      expect(api.writes, hasLength(1));
    },
  );
  testWidgets(
    'explicit refusal offers a confirmed retry without issuing stock',
    (t) async {
      final api = _Farm()..npRefused = true;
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
      expect(find.text(tr.parcelRetryNp), findsOneWidget);
      await t.tap(find.text(tr.parcelRetryNp));
      await t.pumpAndSettle();
      expect(api.writes, isEmpty);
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

    await t.enterText(find.widgetWithText(TextFormField, tr.parcelGross), '2');
    await tap(find.text(tr.parcelCreate));
    for (final e in {
      tr.parcelCity: 'cities',
      tr.parcelBranch: 'branches',
      tr.parcelRecipient: 'recipients',
      tr.parcelContact: 'contacts',
    }.entries) {
      await tap(find.text(e.key));
      if (e.value != 'contacts') {
        await t.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'test',
        );
        await t.pumpAndSettle();
        await tap(find.byTooltip(tr.parcelLookup));
      }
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
