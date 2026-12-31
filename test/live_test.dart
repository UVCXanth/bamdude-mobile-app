import 'dart:io';

import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/live.dart';
import 'package:bamdude_mobile/plate.dart';
import 'package:bamdude_mobile/connect.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class PreviewServer extends BamDude {
  PreviewServer() : super('https://test.invalid');
  bool stale = false;
  int confirmed = 0;
  @override
  Future<List<int>> printers() async => [10, 2];
  @override
  Future<List<Json>> statuses(List<int> ids) async {
    if (stale) throw const FarmError('Connection lost');
    return [
      for (final id in ids)
        {
          'name': 'A1Mini-$id',
          'connected': true,
          'state': 'FINISH',
          'awaiting_plate_clear': true,
          'id': id,
        },
    ];
  }

  @override
  Future<WaitingPrint> waiting(int id) async => demoPlates['A1Mini-4']!;
  @override
  Future<PlateClearResult> clear(
    int id,
    WaitingPrint held,
    List<int>? counts, {
    required bool Function() active,
  }) async {
    expect(id, 2);
    expect(counts, [0, 1]);
    expect(active(), isTrue);
    confirmed++;
    return const PlateClearResult(refusedPositions: 1, alreadyUsed: 1);
  }
}

void main() {
  testWidgets(
    'Restoring HTTP waits for trust and allows local removal without contacting the host',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        sessionKey: '{"server":"http://10.0.0.1","interval":20,"trust":true,"key":"test","access":"","refresh":""}',
      });
      await t.pumpWidget(const FarmApp(home: Connect()));
      await t.pumpAndSettle();
      expect(find.text('Довіряю мережі · Увійти'), findsOneWidget);
      expect(find.byType(LiveFarm), findsNothing);
      await t.tap(find.text('Забути сеанс на пристрої'));
      await t.pumpAndSettle();
      expect(await vault.read(key: sessionKey), isNull);
      expect(find.byType(Checkbox), findsOneWidget);
    },
  );
  test(
    'Shared IPv4 space is limited to 100.64/10 and HTTP still needs consent',
    () {
      for (final host in ['100.64.0.0', '100.100.20.3', '100.127.255.255']) {
        expect(privateAddress(InternetAddress(host)), isTrue);
        final url = 'http://$host:8000';
        expect(() => BamDude(url), throwsA(isA<FarmError>()));
        BamDude(url, trustLan: true).close();
      }
      for (final host in [
        '100.63.255.255',
        '100.128.0.0',
        '101.64.1.2',
        '99.127.1.2',
      ]) {
        expect(privateAddress(InternetAddress(host)), isFalse);
      }
    },
  );
  test('HTTP requires opt in, private IP and explicit origin', () {
    expect(() => BamDude('http://10.0.0.1'), throwsA(isA<FarmError>()));
    for (final host in ['192.168.0.3', '10.1.2.3', '172.31.255.1', 'fd00::1']) {
      expect(privateAddress(InternetAddress(host)), true);
    }
    for (final host in ['8.8.8.8', '172.32.0.1', '::1', '127.0.0.1']) {
      expect(privateAddress(InternetAddress(host)), false);
    }
    expect(
      serverUrl('https://farm.example:8443/').origin,
      'https://farm.example:8443',
    );
    for (final url in [
      'ftp://farm.local',
      'https://a:b@farm',
      'https://farm/other',
      'http://farm?api_key=x',
    ]) {
      expect(() => serverUrl(url), throwsA(isA<FarmError>()));
    }
  });
  test('A superseded plate and a result recorded by another user cannot be accepted', () async {
    final api = PreviewServer();
    addTearDown(api.close);
    for (final field in [
      {'gate_token': 'changed'},
      {'archive_id': 201},
      {'outcome_unchecked': false},
    ]) {
      final p = WaitingPrint.fromJson({
        'archive_id': 104,
        'print_name': 'Комплект корпусів',
        'quantity': 12,
        'defective_count': 0,
        'parts': [
          {'id': 1, 'name': 'Корпус', 'quantity': 8, 'defective': 0},
          {'id': 2, 'name': 'Кришка', 'quantity': 4, 'defective': 0},
        ],
        'gate_token': 'demo-4',
        'outcome_unchecked': true,
        'status': 'completed',
        ...field,
      });
      expect(p.matches(await api.waiting(2)), false);
    }
  });
  testWidgets(
    'HTTP trust resets when editing address and HTTPS needs no exception',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      await t.pumpWidget(const FarmApp(home: Connect()));
      await t.pumpAndSettle();
      final addr = find.byType(TextField).first;
      await t.enterText(addr, 'http://10.0.0.1');
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await t.tap(find.byType(Checkbox));
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      await t.enterText(addr, 'http://10.0.0.2');
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await t.enterText(addr, 'https://farm.test');
      await t.pumpAndSettle();
      expect(find.byType(Checkbox), findsNothing);
    },
  );
  testWidgets(
    'Live cards are ordered naturally, confirm once and lock when stale',
    (t) async {
      await t.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final server = PreviewServer();
      addTearDown(server.close);
      await t.pumpWidget(
        FarmApp(
          home: LiveFarm(
            api: server,
            interval: 20,
            save: (_) async {},
            disconnect: () async {},
            onInterval: (_) {},
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.text('A1Mini-2')).dy,
        lessThan(t.getTopLeft(find.text('A1Mini-10')).dy),
      );
      await t.tap(find.text('Зняти друк').first);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('plus-1')));
      await t.pumpAndSettle();
      expect(server.confirmed, 0);
      await t.tap(find.text('Стіл A1Mini-2 очищено'));
      await t.pumpAndSettle();
      expect(server.confirmed, 1);
      expect(find.textContaining('Перевірте склад'), findsOneWidget);
      expect(find.textContaining('Бракованих деталей'), findsOneWidget);
      server.stale = true;
      await t.pump(const Duration(seconds: 21));
      await t.pumpAndSettle();
      expect(find.textContaining('Застарілі дані'), findsOneWidget);
      await t.drag(find.byType(ListView).first, const Offset(0, -260));
      await t.pumpAndSettle();
      await t.tap(find.text('Зняти друк').first);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('plus-1')), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
}
