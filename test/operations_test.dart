import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bamdude_mobile/alerts.dart';
import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/catalog.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/live.dart';
import 'package:bamdude_mobile/language.dart';
import 'package:bamdude_mobile/queue_page.dart';
import 'package:bamdude_mobile/printer.dart' show PrinterPage;
import 'package:bamdude_mobile/stock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  set contentType(ContentType? v) {}
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.result, [this.statusCode = 200]);
  @override
  final cookies = <Cookie>[];
  final Object? result;
  @override
  final int statusCode;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode(jsonEncode(result))).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError(invocation.memberName.toString());
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.handle);
  final Object Function(Json) handle;
  Json body = {};
  @override
  final headers = _Headers();
  @override
  final cookies = <Cookie>[];
  @override
  set followRedirects(bool v) {}
  @override
  void add(List<int> bytes) {
    body = jsonDecode(utf8.decode(bytes));
  }

  @override
  Future<HttpClientResponse> close() async {
    final result = handle(body);
    return result is _Response ? result : _Response(result);
  }
}

const item = <String, dynamic>{
  'id': 8,
  'status': 'pending',
  'printer_id': 2,
  'position': 0,
  'archive_name': 'Box',
};
const file = <String, dynamic>{
  'id': 7,
  'filename': 'Box.3mf',
  'sliced_for_model': 'A1 Mini',
};
const printer = <String, dynamic>{
  'id': 2,
  'name': 'Mini',
  'connector_identity': 'abc',
  'connected': true,
  'state': 'IDLE',
};
const spool = <String, dynamic>{
  'id': 9,
  'material': 'PETG',
  'weight_used': 2500,
  'label_weight': 3000,
};
final qs = <Json>[
  for (final i in [10, 2])
    {
      'id': i,
      'printer_name': 'A1Mini-$i',
      'printer_model': 'A1 Mini',
      'printer_id': i,
      'is_paused': false,
      'auto_distribute_eligible': true,
    },
];

class _Client extends Fake implements HttpClient {
  @override
  set connectionTimeout(Duration? d) {}
  @override
  set idleTimeout(Duration d) {}
  @override
  set findProxy(String Function(Uri)? v) {}
  bool failReadback = false, lostResponse = false, raced = false;
  _Response? spoolReply;
  _Response? queueReply;
  final swapIds = <int>{};
  _Response preference = _Response(null);
  int? refuseQueue;
  int unauthenticatedReads = 0;
  final writes = <(String, String, Json)>[];
  final reads = <Uri>[];
  bool foldersOnly = false;
  bool stale = false, assigned = false;
  List<Json> auto = [];
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final path = url.path.replaceFirst('/api/v1/', '');
    return _Request((body) {
      if (path == 'auth/refresh') return {'access_token': 'fresh'};
      if (path == 'auth/ws-token') throw const FarmError('REST only');
      if (method == 'GET') reads.add(url);
      if (method == 'GET' && unauthenticatedReads > 0) {
        unauthenticatedReads--;
        throw const FarmError('expired', 401);
      }
      if (method != 'GET') {
        if (refuseQueue != null && body['queue_id'] == refuseQueue) {
          if (lostResponse) throw TimeoutException('no reply');
          throw const FarmError('Mock rejected', 409);
        }
        writes.add((method, path, body));
        if (path == 'queue/' && queueReply != null) return queueReply!;
        if (path == 'inventory/assignments/next-full/2') {
          assigned = true;
          if (spoolReply != null) return spoolReply!;
          if (raced) {
            return _Response({
              'detail': {'error': 'stock_choice_changed', 'message': 'Changed'},
            }, 409);
          }
          if (lostResponse) throw TimeoutException('reply lost');
        }
        if (path == 'inventory/assignments') assigned = true;
        if (path == 'auto-queue/rebalance') {
          return {
            'converted': 1,
            'skipped': [
              {'id': 9},
            ],
          };
        }
        return body;
      }
      return switch (path) {
        'queues/' => qs,
        'print-option-preferences/A1%20Mini' => preference,
        'printers/' => [
          {
            ...printer,
            'serial_number': 'ABC-test',
            'swap_mode_enabled': swapIds.contains(2),
          },
          if (swapIds.contains(10)) {'id': 10, 'swap_mode_enabled': true},
        ],
        'hms/descriptions' => {'descriptions': <String, dynamic>{}},
        'inventory/assignments' when failReadback && assigned =>
          throw TimeoutException('readback'),
        'archives/' => {
          'data': [file],
          'meta': {'total': 1, 'last_page': 1},
        },
        'library/folders' => [
          {'id': 10, 'name': 'Box 10', 'children': [], 'file_count': 0},
          {
            'id': 2,
            'name': 'Box 2',
            'file_count': 1,
            'children': [
              {'id': 3, 'name': 'Inner', 'file_count': 1, 'children': []},
            ],
          },
        ],
        'library/files/'
            when url.queryParameters['folder_id'] == '10' ||
                (foldersOnly &&
                    url.queryParameters['include_root'] == 'true') =>
          {
            'items': [],
            'meta': {'total': 0, 'last_page': 0},
          },
        'library/files/'
            when url.queryParameters['include_root'] == 'false' ||
                url.queryParameters['folder_id'] == '3' =>
          {
            'items': [
              {...file, 'folder_id': 3, 'filename': 'InnerFile.3mf'},
            ],
            'meta': {'total': 1, 'last_page': 1},
          },
        'library/files/' when url.queryParameters['folder_id'] == '2' => {
          'items': [
            {...file, 'folder_id': 2, 'filename': 'Part.3mf'},
          ],
          'meta': {'total': 1, 'last_page': 1},
        },
        'library/files/' => {
          'items': [
            {...file, 'filename': 'Library.3mf'},
          ],
          'meta': {'total': 1, 'last_page': 1},
        },
        'queue/' => [item],
        'queue/8' => {...item, if (stale) 'status': 'printing'},
        'auto-queue/' => auto,
        'auto-queue/8' => item,
        'queue/forecast' => {'printers': []},
        'archives/7' => file,
        'archives/7/plates' => {
          'has_gcode': true,
          'plates': [
            {
              'index': 1,
              'print_time_seconds': 3600,
              'filament_used_grams': 570,
            },
          ],
        },
        'spoolman/status' => {'enabled': false},
        'inventory/assignments/next-full/2' => [
          {
            'ams_id': 255,
            'tray_id': 0,
            'previous_spool_id': null,
            'spool_id': 9,
            'group': {
              'material': 'PETG',
              'label_weight': 3000,
              'rgba': '000000FF',
            },
            'preview_token': 'fixture',
          },
        ],
        'inventory/spools' => [spool],
        'inventory/assignments' => [
          if (assigned)
            {
              'id': 1,
              'printer_id': 2,
              'ams_id': 255,
              'tray_id': 0,
              'spool_id': 9,
            },
        ],
        'printers/status/batch' => {'2': printer},
        _ => throw StateError(path),
      };
    });
  }
}

void main() {
  late _Client http;
  late BamDude api;
  setUp(() {
    http = _Client();
    api = HttpOverrides.runZoned(
      () => BamDude('https://example.invalid')..key = 'fake',
      createHttpClient: (_) => http,
    );
  });
  test('Partial dispatch names both printers and excludes accepted jobs from retry', () async {
    http.refuseQueue = 2;
    try {
      await api.enqueue(file, false, 1, qs, 3, true, false, () => true);
      fail('expected refusal');
    } on DispatchFailure catch (e) {
      expect(e.message, contains('A1Mini-10'));
      expect(e.message, contains('A1Mini-2'));
      expect(e.deselect, {10});
      expect(http.writes.map((w) => w.$3['queue_id']), [10]);
    }
  });
  test(
    'An expired adopted token can rotate once without retrying writes',
    () async {
      http.unauthenticatedReads = 2;
      var sync = 0;
      api
        ..access = 'old'
        ..refresh = 'old-refresh'
        ..key = ''
        ..synchronizeRenewal = (renew) async {
          if (++sync == 1) {
            api.access = 'adopted';
            api.refresh = 'adopted-refresh';
          } else {
            await renew();
          }
        };
      await api.queues();
      expect(sync, 2);
      expect(api.access, 'fresh');
      expect(http.writes, isEmpty);
    },
  );
  testWidgets('Auto feed stays explicit and independent of manual selection', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(FarmApp(home: Dispatch(api, file, false)));
    await t.pumpAndSettle();
    Future<void> toggle(String label) async {
      await t.ensureVisible(find.text(label));
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    bool value(String label) => t
        .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, label))
        .value;
    expect(value(tr.msgUseAMS), false);
    await toggle(tr.msgAutoQueue93);
    expect(value(tr.autoFeed), true);
    await toggle(tr.autoFeed);
    await toggle(tr.msgAutoQueue93);
    await toggle(tr.msgUseAMS);
    await toggle(tr.msgAutoQueue93);
    expect(value(tr.autoFeed), false);
    expect(http.writes, isEmpty);
  });
  testWidgets(
    'Queue confirmation survives crossing the navigation breakpoint',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.binding.setSurfaceSize(const Size(400, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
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
      await t.tap(find.byType(NavigationDestination).at(1));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(tr.msgRemove));
      await t.pumpAndSettle();
      await t.binding.setSurfaceSize(const Size(900, 600));
      await t.pumpAndSettle();
      expect(http.writes, isEmpty);
      await t.tap(find.text(tr.msgConfirm));
      await t.pumpAndSettle();
      expect(http.writes.single.$1, 'DELETE');
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final size in [const Size(360, 780), const Size(1024, 768)]) {
    testWidgets('A root containing only folders opens at $size', (t) async {
      http.foldersOnly = true;
      await t.binding.setSurfaceSize(size);
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(FarmApp(home: CatalogPage(api)));
      await t.pumpAndSettle();
      expect(find.text('Папки · 2'), findsOneWidget);
      expect(find.text('Library.3mf'), findsNothing);
      await t.tap(find.text('Box 2'));
      await t.pumpAndSettle();
      expect(find.text('Part.3mf'), findsOneWidget);
      expect(find.text('Inner'), findsOneWidget);
      expect(http.writes, isEmpty);
    });
    testWidgets('Farm sections and both file sources at $size', (t) async {
      await t.binding.setSurfaceSize(size);
      addTearDown(() => t.binding.setSurfaceSize(null));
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
      Future<void> open(String name, String expected) async {
        await t.tap(find.text(name).last);
        await t.pumpAndSettle();
        expect(find.textContaining(expected), findsWidgets);
      }

      await open('Черги', 'Авто-черга');
      await open('Ще', 'Файли');
      await open('Файли', 'Library.3mf');
      expect(find.text('Box 2'), findsOneWidget);
      await open('Архів', 'Box.3mf');
      await open('Бібліотека', 'Library.3mf');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await open('Склад', 'PETG');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await open('Огляд', 'Ферма');
      expect(http.writes, isEmpty);
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'Browse nested and empty folders, search across folders, restore path and go back',
    (t) async {
      await t.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(FarmApp(home: CatalogPage(api)));
      await t.pumpAndSettle();
      expect(
        http.reads
            .firstWhere((u) => u.path.endsWith('/files/'))
            .queryParameters['include_root'],
        'true',
      );
      expect(
        t.getTopLeft(find.text('Box 2')).dy,
        lessThan(t.getTopLeft(find.text('Box 10')).dy),
      );
      expect(find.text('Inner'), findsNothing);
      expect(find.byTooltip('Наступна сторінка'), findsNothing);
      Future<void> tap(String name) async {
        await t.tap(find.text(name));
        await t.pumpAndSettle();
      }

      Future<void> back() async {
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }

      await tap('Box 2');
      expect(find.text('Part.3mf'), findsOneWidget);
      expect(find.text('Library.3mf'), findsNothing);
      await tap('Inner');
      expect(find.text('InnerFile.3mf'), findsOneWidget);
      expect(http.reads.last.queryParameters['folder_id'], '3');
      await back();
      expect(find.text('Part.3mf'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Inner');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.textContaining('Box 2 › Inner'), findsOneWidget);
      expect(http.reads.last.queryParameters, containsPair('q', 'Inner'));
      expect(http.reads.last.queryParameters.containsKey('folder_id'), isFalse);
      await t.tap(find.byTooltip('Очистити пошук'));
      await t.pumpAndSettle();
      expect(find.text('Part.3mf'), findsOneWidget);
      await tap('Корінь');
      await tap('Box 10');
      expect(find.textContaining('немає файлів'), findsOneWidget);
      await back();
      expect(find.text('Library.3mf'), findsOneWidget);
      expect(
        http.reads.where((u) => u.path.endsWith('/folders')),
        hasLength(1),
      );
      expect(http.writes, isEmpty);
    },
  );
  test('QR accepts only unique local v2 IDs and keys', () {
    const qr =
        'https://private/inventory?src=local&v=2&spool=42&key=1234567890abcdef1234567890abcdef';
    expect(spoolLabel(qr)?.id, 42);
    for (final value in [
      '$qr&spool=3',
      qr.replaceFirst('local', 'remote'),
      qr.substring(0, qr.length - 1),
      'javascript:alert(42)',
    ]) {
      expect(spoolLabel(value), isNull);
    }
  });
  test('A stale selection and a backgrounded page cannot delete', () async {
    http.stale = true;
    await expectLater(
      api.queueAction(item, false, 'delete', () => true),
      throwsA(isA<FarmError>()),
    );
    http.stale = false;
    await expectLater(
      api.queueAction(item, false, 'delete', () => false),
      throwsA(isA<FarmError>()),
    );
    expect(http.writes, isEmpty);
    await api.queueAction(item, false, 'delete', () => true);
    expect(http.writes.single.$1, 'DELETE');
  });
  test(
    'Auto queue validates the entire order and reports skipped jobs',
    () async {
      final next = {...item, 'id': 9, 'position': 1};
      http.auto = [next, item];
      final order = sortedPending(http.auto);
      await api.queueAction(item, true, 'down', () => true, order: order);
      expect(http.writes.single.$3['items'], [
        {'id': 9, 'position': 0},
        {'id': 8, 'position': 1},
      ]);
      expect(await api.balance(order, () => true), contains('пропущено 1'));
      http.auto = [item];
      await expectLater(
        api.queueAction(item, true, 'down', () => true, order: order),
        throwsA(isA<FarmError>()),
      );
      expect(http.writes.length, 2);
    },
  );
  test(
    'Wrong printer profile aborts before sending even the first copy',
    () async {
      await expectLater(
        api.enqueue(
          file,
          false,
          1,
          [
            qs.first,
            {...qs.last, 'printer_model': 'P1S'},
          ],
          2,
          true,
          false,
          () => true,
        ),
        throwsA(isA<FarmError>()),
      );
      expect(http.writes, isEmpty);
    },
  );
  test('Independent queue and routing controls', () async {
    await api.toggleQueue(qs.first, false, () => true);
    await api.toggleQueue(qs.first, true, () => true);
    expect(http.writes.map((e) => e.$3), [
      {'is_paused': true},
      {'auto_distribute_eligible': false},
    ]);
  });
  testWidgets('Direct dispatch shows Swap Mode before confirmation', (t) async {
    http.swapIds.add(2);
    await t.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(FarmApp(home: Dispatch(api, file, false)));
    await t.pumpAndSettle();
    final target = find.text('A1Mini-2 · Swap Mode');
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
    await t.tap(find.text(tr.msgQueuePcs('1')));
    await t.pumpAndSettle();
    expect(find.textContaining(tr.swapNotice), findsOneWidget);
    await t.tap(find.text(tr.msgBack));
    await t.pumpAndSettle();
    expect(http.writes, isEmpty);
  });
  test('Copies per queue and explicit auto routing', () async {
    await api.enqueue(file, false, 1, qs, 3, true, false, () => true);
    await api.enqueue(file, false, 1, [], 2, true, false, () => true);
    expect(http.writes.map((e) => e.$2), ['queue/', 'queue/', 'auto-queue/']);
    expect(http.writes.map((e) => e.$3['queue_id']), [10, 2, null]);
    expect(http.writes.map((e) => e.$3['quantity']), [3, 3, 2]);
    expect(http.writes.every((e) => e.$3['manual_start'] == true), isTrue);
    for (final write in http.writes) {
      expect(write.$3, isNot(contains('execute_swap_macros')));
      expect(write.$3, isNot(contains('swap_macro_events')));
    }
  });
  test('Only Swap Mode gets the web defaults, even in a mixed batch', () async {
    http.swapIds.add(2);
    await api.enqueue(file, false, 1, qs, 1, true, false, () => true);
    expect(http.writes.first.$3, isNot(contains('execute_swap_macros')));
    final body = http.writes.last.$3;
    expect(body['queue_id'], 2);
    expect(body['execute_swap_macros'], true);
    expect(body['swap_macro_events'], [
      'swap_mode_start',
      'swap_mode_change_table',
    ]);
    http.reads.clear();
    await api.enqueue(file, false, 1, [], 1, true, false, () => true);
    expect(http.writes.last.$3, isNot(contains('execute_swap_macros')));
    expect(http.writes.last.$3, isNot(contains('swap_macro_events')));
    expect(
      http.reads.any(
        (u) => u.path.contains('printers/') || u.path.contains('preferences'),
      ),
      isFalse,
    );
  });
  for (final (execute, events) in [
    (false, ['swap_mode_start']),
    (true, <String>[]),
    (true, ['swap_mode_change_table']),
  ]) {
    test(
      'Swap preferences preserved for both printers: $execute $events',
      () async {
        http.swapIds.addAll([10, 2]);
        http.preference = _Response({
          'printer_model': 'A1 Mini',
          'options': {
            'swap_macros': {'execute': execute, 'events': events},
          },
        });
        await api.enqueue(file, false, 1, qs, 1, false, false, () => true);
        expect(
          http.reads.where((u) => u.path.contains('preferences')),
          hasLength(1),
        );
        for (final write in http.writes) {
          final enabled = execute && events.isNotEmpty;
          expect(write.$3['execute_swap_macros'], enabled);
          expect(write.$3['swap_macro_events'], enabled ? events : null);
        }
      },
    );
  }
  test(
    'Changed swap mode or unreadable preference stops the batch before writes',
    () async {
      http.swapIds.add(2);
      for (final targets in [
        [
          qs.first,
          {...qs.last, 'swap_mode_enabled': false},
        ],
        qs,
      ]) {
        http.preference = _Response({'options': {}});
        await expectLater(
          api.enqueue(file, false, 1, targets, 1, true, false, () => true),
          throwsA(isA<FarmError>()),
        );
        expect(http.writes, isEmpty);
      }
    },
  );
  test('Unknown swap source explains rejection without retrying or stripping events', () async {
    http.swapIds.add(2);
    http.queueReply = _Response({
      'detail': {'code': 'swap_source_unknown'},
    }, 409);
    await expectLater(
      api.enqueue(file, false, 1, [qs.last], 1, true, false, () => true),
      throwsA(
        isA<DispatchFailure>().having(
          (e) => e.message,
          'message',
          contains(tr.swapSourceUnknown),
        ),
      ),
    );
    expect(http.writes.single.$3['execute_swap_macros'], true);
  });
  test('A missing response excludes both pending verification and accepted printers from retry', () async {
    http.refuseQueue = 2;
    http.lostResponse = true;
    try {
      await api.enqueue(file, false, 1, qs, 1, true, false, () => true);
      fail('expected timeout');
    } on DispatchFailure catch (e) {
      expect(e.message, contains(tr.queueUncertain));
      expect(e.deselect, {10, 2});
      expect(http.writes.length, 1);
    }
  });
  test(
    'A completed assignment with failed readback is not sent twice',
    () async {
      http.failReadback = true;
      await expectLater(
        api.setSlot(printer, 255, 0, null, spool, false, () => true),
        throwsA(
          isA<FarmError>().having(
            (e) => e.message,
            'message',
            tr.msgAssignmentUnconfirmedRefreshInventory,
          ),
        ),
      );
      expect(http.writes.length, 1);
    },
  );
  test('HMS catalogue follows the selected language', () async {
    final initial = language.value;
    addTearDown(() => language.value = initial);
    await api.printers();
    for (final lang in ['en', 'uk']) {
      language.value = Locale(lang);
      await api.hms(2);
      expect(http.reads.last.queryParameters['lang'], lang);
    }
  });
  test('Full stock uses the exact offer and reads back its input', () async {
    final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
    expect(
      await api.confirmFullSpool(printer, offer, () => true),
      contains('#9'),
    );
    expect(http.writes.single.$2, 'inventory/assignments/next-full/2');
    expect(http.writes.single.$3, {
      'ams_id': 255,
      'tray_id': 0,
      'spool_id': 9,
      'preview_token': 'fixture',
    });
  });
  test(
    'Auto won the slot: display the current reel without a second POST',
    () async {
      http.raced = true;
      final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
      expect(
        await api.confirmFullSpool(printer, offer, () => true),
        '${tr.currentFullSpool} #9',
      );
      expect(http.writes.length, 1);
    },
  );
  for (final configured in [true, false, null]) {
    test('One confirmed assignment with configured=$configured', () async {
      http.spoolReply = _Response({'spool_id': 9, 'configured': ?configured});
      final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
      final result = await api.confirmFullSpool(printer, offer, () => true);
      final suffix = switch (configured) {
        true => '. ${tr.spoolProfileSent}',
        false => '. ${tr.spoolProfileDeferred}',
        null => '',
      };
      expect(result, '${tr.fullSpoolAssigned} #9$suffix');
      expect(http.writes.length, 1);
    });
  }
  test('Legacy stock change also reads the current spool', () async {
    http.spoolReply = _Response({'detail': 'stock_choice_changed'}, 409);
    final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
    expect(
      await api.confirmFullSpool(printer, offer, () => true),
      '${tr.currentFullSpool} #9',
    );
    expect(http.writes.length, 1);
  });
  test(
    'Changed stock with the same binding shows the server message',
    () async {
      http.spoolReply = _Response({
        'detail': {'error': 'stock_choice_changed', 'message': 'Choose again'},
      }, 409);
      final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
      await expectLater(
        api.confirmFullSpool(printer, {
          ...offer,
          'previous_spool_id': 9,
        }, () => true),
        throwsA(
          isA<FarmError>().having((e) => e.message, 'message', 'Choose again'),
        ),
      );
      expect(http.writes.length, 1);
    },
  );
  for (final status in [403, 404, 409]) {
    test(
      'Access or unrelated conflict $status is not a successful assignment',
      () async {
        http.spoolReply = _Response({
          'detail': {
            'error': 'another_conflict',
            'message': 'stock_choice_changed',
          },
        }, status);
        final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
        await expectLater(
          api.confirmFullSpool(printer, offer, () => true),
          throwsA(isA<FarmError>().having((e) => e.status, 'status', status)),
        );
        expect(http.writes.length, 1);
      },
    );
  }
  test('Expired UI, changed job and no stock cannot take a reel', () async {
    final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
    await expectLater(
      api.confirmFullSpool(printer, offer, () => false),
      throwsA(isA<FarmError>()),
    );
    await expectLater(
      api.confirmFullSpool({...printer, 'state': 'PAUSE'}, offer, () => true),
      throwsA(isA<FarmError>()),
    );
    await expectLater(
      api.confirmFullSpool(printer, {...offer, 'spool_id': null}, () => true),
      throwsA(isA<FarmError>()),
    );
    expect(http.writes, isEmpty);
  });
  test('Unknown response is not replayed', () async {
    http.lostResponse = true;
    final offer = (await api.fullSpoolOffers(2))[(255, 0)]!;
    await expectLater(
      api.confirmFullSpool(printer, offer, () => true),
      throwsA(isA<FarmError>()),
    );
    expect(http.writes.length, 1);
  });
  testWidgets('Confirm a new reel on the external input of a narrow phone', (
    t,
  ) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final p = <String, dynamic>{
      ...printer,
      'vt_tray': [
        {'id': 254, 'tray_type': 'PETG'},
      ],
      'temperatures': <String, dynamic>{},
    };
    final value = ValueNotifier<Json?>(p);
    await t.pumpWidget(
      FarmApp(
        home: PrinterPage(
          initial: p,
          printer: value,
          api: api,
          refresh: () async {},
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text(tr.newFullSpool),
      230,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(find.text(tr.newFullSpool));
    await t.pumpAndSettle();
    await t.tap(find.text(tr.newFullSpool));
    await t.pumpAndSettle();
    expect(http.writes, isEmpty);
    expect(find.textContaining('#9'), findsOneWidget);
    await t.tap(find.text(tr.msgConfirm));
    await t.pumpAndSettle();
    expect(http.writes.single.$2, 'inventory/assignments/next-full/2');
    expect(find.text(tr.newFullSpool), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    value.dispose();
  });
  test('Assignment reads back and rejects reuse', () async {
    await api.setSlot(printer, 255, 0, null, spool, false, () => true);
    await expectLater(
      api.setSlot(printer, 255, 0, null, spool, false, () => true),
      throwsA(isA<FarmError>()),
    );
    expect(http.writes.length, 1);
  });
  test('Warnings require one known spool and connected printers', () {
    final link = {'spool': spool};
    expect(shortage(570, [link]), contains('70 г'));
    expect(shortage(570, [link, link]), isNull);
    expect(shortage(570, []), isNull);
    expect(event({...printer, 'state': 'FAILED'}), 'Помилка друку');
    expect(event({...printer, 'state': 'FINISH', 'connected': false}), isNull);
    expect(
      event({
        ...printer,
        'state': 'PAUSE',
        'hms_errors': [
          {'message': 'filament runout'},
        ],
      }),
      'Закінчився філамент',
    );
  });
  testWidgets(
    'Narrow phone queue, dispatch and stock remain read-only until confirmed',
    (t) async {
      await t.binding.setSurfaceSize(const Size(340, 720));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        FarmApp(home: QueuePage(api, [], (_) async {}, () async {})),
      );
      await t.pumpAndSettle();
      expect(find.text('Авто-черга'), findsOneWidget);
      await t.tap(find.byTooltip('Видалити'));
      await t.pumpAndSettle();
      await t.tap(find.text('Назад'));
      await t.pumpAndSettle();
      http.assigned = true;
      await t.pumpWidget(FarmApp(home: Dispatch(api, file, false)));
      await t.pumpAndSettle();
      expect(find.text('Ручний старт'), findsOneWidget);
      expect(find.textContaining('Бракує'), findsOneWidget);
      await t.pumpWidget(FarmApp(home: StockPage(api)));
      await t.pumpAndSettle();
      expect(find.textContaining('PETG'), findsOneWidget);
      expect(http.writes, isEmpty);
    },
  );
}
