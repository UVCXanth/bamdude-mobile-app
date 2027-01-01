import 'dart:async';

import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/orders.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Farm extends Fake implements BamDude {
  @override
  String? sessionId = 'session';
  @override
  String key = '';
  int? plan;
  @override
  Future<dynamic> setOrderQuantity(
    int id,
    int line,
    int quantity,
    Active active,
  ) async {
    expect(active(), isTrue);
    expect((id, line, plan), (2, 7, 100));
    plan = quantity;
    return readPath('projects/2');
  }

  String token = 'a' * 64;
  int held = 60;
  int? reserved = 4;
  String name = "Корпуси";
  bool timedOut = false;
  bool toStock = false;
  final writes = <(String, Json)>[];
  final reads = <String>[];
  final fresh = ValueNotifier(true);
  Json get order => {
    'id': 2,
    'name': name,
    'code': 'OR-2',
    'stage': 'printing',
    'status': 'active',
    'customer_name': 'Лабораторія',
    'customer_id': 5,
  };
  Json get figures => {
    'covered_units': 91,
    'ordered': 100,
    'remaining': 9,
    'issued_units': 0,
    'held_units': 60,
    'printed': 91,
    'defective': 0,
    'from_stock_units': 0,
    'prints_in_progress': 1,
    'prints_queued': 3,
  };
  @override
  Future<dynamic> readPath(String path, {String? identity}) async {
    reads.add(path);
    if (path.startsWith('projects/?')) {
      return {
        'items': [
          {...order, ...figures},
        ],
        'meta': {'last_page': 1},
      };
    }
    if (path == 'projects/2') {
      return {
        ...order,
        'figures': {
          ...figures,
          'dispatch': {
            'ordered': 100,
            'available': 91,
            'held': 60,
            'issued': 0,
            'outstanding': 100,
            'shortfall': 9,
          },
        },
        'lines': [
          {
            'id': 7,
            'product_name': 'Вал',
            'mode': 'parts',
            'held': 60,
            'issued': 0,
            'parts': [
              {
                'name': 'Гвинт',
                'usable': 91,
                'need': 100,
                'remaining': 9,
                'in_progress': 5,
                'queued': 4,
              },
            ],
          },
        ],
      };
    }
    if (path == 'projects/2/lines/7/recount') {
      return {
        'token': token,
        'blocked': null,
        'parts': [
          {'part_id': 55, 'name': 'Гвинт', 'book': 31, 'protected': 60},
        ],
        'box': {'book': 91, 'held': 60, 'reserved': ?reserved},
      };
    }
    if (path == 'projects/2/fulfilment') {
      return {
        if (plan != null)
          'seen': <String, dynamic>{'issue_id': 4, 'write_off_id': 0},
        'closes_to_stock': toStock,
        'customer_id': 5,
        'recipient': {'name': 'Ігор'},
        'can_assemble': 0,
        'can_receive': 31,
        'lines': [
          if (plan != null)
            <String, dynamic>{
              'line_id': 7,
              'product_id': 6,
              'product_name': 'Gear',
              'mode': 'product',
              'ordered': plan,
              'issued': 40,
              'held': 0,
              'can_receive': plan! - 40,
              'can_assemble': 0,
              'over': 125 - plan!,
              'parts': <Json>[],
            }
          else
            {
              'line_id': 7,
              'product_name': 'Вал',
              'mode': 'parts',
              'parts': [
                {
                  'part_id': 55,
                  'name': 'Гвинт',
                  'wanted': 100,
                  'held': held,
                  'issued': 0,
                  'can_receive': 31,
                },
              ],
            },
        ],
      };
    }
    if (path.startsWith('projects/2/archives?')) {
      return [
        {'id': 10, 'status': 'completed', 'quantity': 20, 'defective_count': 3},
      ];
    }
    if (path == 'projects/2/archives/10/parts') {
      return {
        'archive_id': 10,
        'quantity': 20,
        'defective_count': 3,
        'parts': [
          {'id': 15, 'name': 'Кришка', 'quantity': 20, 'defective': 3},
        ],
      };
    }
    if (path == 'projects/2/timeline?limit=100') {
      return [
        {
          'event_type': 'parts_recounted',
          'metadata': {
            'note': 'Уточнення',
            'parts': [
              {
                'name': 'Кришка',
                'before': 31,
                'after': 28,
                'box_before': 91,
                'box_after': 88,
              },
            ],
          },
        },
      ];
    }
    throw StateError(path);
  }

  @override
  Future<dynamic> postPath(
    String path,
    Json body, {
    bool Function()? active,
  }) async {
    expect(active?.call(), true);
    writes.add((path, body));
    if (timedOut) throw TimeoutException('test');
    if (path.endsWith('/defects')) return <String, dynamic>{'already_used': 2};
    return <String, dynamic>{};
  }
}

Future<_Farm> _show(WidgetTester t, {int? id = 2}) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final api = _Farm();
  await t.pumpWidget(
    FarmApp(
      home: OrdersPage(api: api, fresh: api.fresh, initialId: id),
    ),
  );
  await t.pumpAndSettle();
  return api;
}

Future<void> tap(WidgetTester t, String label) async {
  final findLabel = find.text(label);
  await t.ensureVisible(findLabel);
  await t.pumpAndSettle();
  await t.tap(findLabel);
  await t.pumpAndSettle();
}

Future<void> quantity(WidgetTester t, String count) async {
  await t.enterText(find.byType(TextFormField).first, count);
  await t.pumpAndSettle();
}

Future<void> box(WidgetTester t) async {
  await tap(t, 'Перерахувати деталі');
  await tap(t, 'Уся коробка · 91 шт.\nУ тому числі в резерві 60');
  await quantity(t, '88');
  await t.enterText(find.byType(TextFormField).last, 'Уточнення');
  await tap(t, 'Перевірити');
}

void main() {
  testWidgets(
    'partially issued order only grows by the extra units in this batch',
    (t) async {
      final api = await _show(t)
        ..plan = 100;
      await tap(t, 'Склад');
      await tap(t, 'Видати · до 85');
      await quantity(t, '75');
      await tap(t, 'Перевірити');
      expect(find.textContaining('100 → 115 (+15)'), findsOneWidget);
      expect(api.plan, 100);
      expect(api.writes, isEmpty);
      await tap(t, 'Підтвердити');
      expect(api.plan, 115);
      expect(api.writes.single.$2['lines'], [
        {'line_id': 7, 'receive': 75, 'issue': 75},
      ]);
      expect(api.writes.single.$2['seen'], {'issue_id': 4, 'write_off_id': 0});
    },
  );
  testWidgets('stale order reloads before entering a recount', (t) async {
    final api = await _show(t);
    api.name = 'Оновлене замовлення';
    await tap(t, 'Перерахувати деталі');
    expect(find.text(changed.message), findsOneWidget);
    expect(find.text(api.name), findsOneWidget);
    expect(api.reads.where((p) => p.endsWith('/recount')), isEmpty);
    expect(api.writes, isEmpty);
  });
  testWidgets('a change in free-stock reservations blocks the recount', (
    t,
  ) async {
    final api = await _show(t);
    await box(t);
    api.reserved = 10;
    await tap(t, 'Підтвердити');
    expect(api.writes, isEmpty);
  });
  testWidgets('older servers warn when the excluded quantity is unknown', (
    t,
  ) async {
    final api = await _show(t);
    api.reserved = null;
    await tap(t, 'Перерахувати деталі');
    expect(find.textContaining('Сервер не вказав'), findsOneWidget);
  });
  testWidgets('progress and dispatch use separate denominators and colours', (
    t,
  ) async {
    await _show(t);
    final progress = t.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator).first,
    );
    expect(progress.value, 0.91);
    expect(progress.color, const Color(0xff00ae42));
    final segments = t
        .widgetList<Expanded>(find.byType(Expanded))
        .where((w) => w.child is ColoredBox);
    expect(segments.map((w) => w.flex), [91, 9]);
    expect(segments.map((w) => (w.child as ColoredBox).color), [
      const Color(0xff0ea5e9),
      const Color(0xff64748b),
    ]);
  });
  testWidgets('list opens server dispatch and recount journal', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await _show(t, id: null);
    await tap(t, 'Корпуси');
    expect(find.text('До видачі бракує 9'), findsOneWidget);
    await t.drag(find.text('Склад'), const Offset(-200, 0));
    await t.pumpAndSettle();
    await tap(t, 'Журнал');
    expect(find.textContaining('коробка 91 → 88'), findsOneWidget);
  });
  testWidgets('box validates held floor, reason and explicit confirmation', (
    t,
  ) async {
    final api = await _show(t);
    await tap(t, 'Перерахувати деталі');
    await tap(t, 'Уся коробка · 91 шт.\nУ тому числі в резерві 60');
    expect(find.textContaining('Не враховуйте 4 шт.'), findsWidgets);
    await quantity(t, '59');
    await tap(t, 'Перевірити');
    expect(find.text('Вкажіть причину'), findsOneWidget);
    expect(find.textContaining('Введіть від 60'), findsOneWidget);
    await quantity(t, '88');
    await t.enterText(find.byType(TextFormField).last, 'Уточнення');
    await tap(t, 'Перевірити');
    expect(find.textContaining('залишиться 28'), findsOneWidget);
    expect(api.writes, isEmpty);
    await tap(t, 'Підтвердити');
    expect(api.writes.single.$1, 'projects/2/lines/7/recount');
    expect(api.writes.single.$2, {
      'expected_token': api.token,
      'whole_box': true,
      'reason': 'Уточнення',
      'parts': [
        {'part_id': 55, 'actual': 88},
      ],
    });
  });
  testWidgets('token changed before confirmation', (t) async {
    final api = await _show(t);
    await box(t);
    api.token = 'b' * 64;
    await tap(t, 'Підтвердити');
    expect(api.writes, isEmpty);
    expect(find.text(changed.message), findsOneWidget);
  });
  for (final held in [0, 60]) {
    testWidgets('direct issue receives only the missing parts, held=$held', (
      t,
    ) async {
      final api = await _show(t)
        ..held = held;
      await tap(t, 'Склад');
      await tap(t, 'Видати · до ${held + 31}');
      await quantity(t, '${held + 20}');
      await tap(t, 'Перевірити');
      expect(find.textContaining('Прийняти автоматично: 20'), findsOneWidget);
      expect(api.writes, isEmpty);
      await tap(t, 'Підтвердити');
      expect(api.writes.single.$2['lines'], [
        {
          'line_id': 7,
          'parts': [
            {'part_id': 55, 'receive': 20, 'issue': held + 20},
          ],
        },
      ]);
    });
  }
  testWidgets('stale feed blocks confirmed issue', (t) async {
    final api = await _show(t);
    await tap(t, 'Склад');
    await tap(t, 'Видати · до 91');
    await quantity(t, '12');
    await tap(t, 'Перевірити');
    api.fresh.value = false;
    await tap(t, 'Підтвердити');
    expect(api.writes, isEmpty);
  });
  testWidgets('changed stock blocks issue and stock-only orders hide issue', (
    t,
  ) async {
    final api = await _show(t);
    await tap(t, 'Склад');
    await tap(t, 'Видати · до 91');
    await quantity(t, '12');
    await tap(t, 'Перевірити');
    api.held = 58;
    api.toStock = true;
    await tap(t, 'Підтвердити');
    expect(api.writes, isEmpty);
    expect(find.textContaining('Видати ·'), findsNothing);
  });
  for (final issue in [true, false]) {
    testWidgets('single stock operation, issue=$issue, no automatic retry', (
      t,
    ) async {
      final api = await _show(t);
      api.timedOut = issue;
      await tap(t, 'Склад');
      await tap(t, issue ? 'Видати · до 91' : 'Прийняти · до 31');
      await quantity(t, '12');
      await tap(t, 'Перевірити');
      expect(api.writes, isEmpty);
      await tap(t, 'Підтвердити');
      expect(api.writes.single.$1, 'projects/2/fulfilment');
      expect(api.writes.single.$2, {
        'lines': [
          {
            'line_id': 7,
            'parts': [
              {'part_id': 55, if (issue) 'issue': 12 else 'receive': 12},
            ],
          },
        ],
        if (issue) 'recipient': {'name': 'Ігор'},
        'complete': false,
      });
      expect(api.reads.last, 'projects/2/fulfilment');
      if (issue) {
        expect(find.textContaining('Результат невідомий'), findsOneWidget);
      }
    });
  }
  testWidgets('defects replace absolute counts under the order only', (
    t,
  ) async {
    final api = await _show(t);
    await tap(t, 'Друки');
    await tap(t, 'Виправити брак');
    await quantity(t, '5');
    await tap(t, 'Перевірити');
    await tap(t, 'Підтвердити');
    expect(find.textContaining('на склад: 2.'), findsOneWidget);
    expect(api.writes.single.$1, 'projects/2/archives/10/defects');
    expect(api.writes.single.$2, {
      'parts': [
        {'id': 15, 'defective': 5},
      ],
    });
  });
}
