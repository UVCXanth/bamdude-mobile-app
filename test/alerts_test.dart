import 'package:bamdude_mobile/alerts.dart';
import 'package:bamdude_mobile/bamdude.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final saved = <String, dynamic>{};
  final sent = <int>[];
  Json finished(int id, [int archive = 1]) => {
    'id': id,
    'connected': true,
    'state': 'FINISH',
    'current_archive_id': archive,
  };
  Future<bool> reportRows(List<Json> rows, {bool offline = false, int? fail}) {
    final current = {...saved};
    return notifyPrinters(
      rows,
      current,
      enabled: true,
      eta: 5,
      offline: offline,
      persist: () async {
        saved
          ..clear()
          ..addAll(current);
      },
      show: (p) async {
        if (p['id'] == fail) throw StateError('notification unavailable');
        sent.add(p['id']);
        return true;
      },
    );
  }

  setUp(() {
    saved.clear();
    sent.clear();
  });
  test(
    'a failed display retries only that printer on the next report',
    () async {
      final rows = [finished(1), finished(2), finished(3)];
      await reportRows([
        for (final p in rows) {...p, 'state': 'RUNNING'},
      ]);
      expect(sent, isEmpty);
      expect(await reportRows(rows, fail: 2), isFalse);
      expect(sent, [1, 3]);
      expect(await reportRows(rows), isTrue);
      expect(sent, [1, 3, 2]);
      await reportRows(rows);
      expect(sent, [1, 3, 2]);
    },
  );
  for (final offline in [false, true]) {
    test('same print after reconnect, offline alerts = $offline', () async {
      final lost = <String, dynamic>{'id': 1, 'connected': false};
      await reportRows([finished(1)]);
      await reportRows([lost], offline: offline);
      await reportRows([lost], offline: offline);
      await reportRows([finished(1)], offline: offline);
      expect(sent, offline ? [1] : isEmpty);
      sent.clear();
      await reportRows([finished(1, 2)], offline: offline);
      expect(sent, [1]);
    });
  }
}
