import 'dart:convert';

import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/session.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('A failed vault write never rolls a rotated token back', () async {
    const origin = 'https://example.invalid';
    final storage = {
      sessionKey: jsonEncode({
        'id': 'one',
        'server': origin,
        'access': 'a0',
        'refresh': 'r0',
      }),
    };
    FlutterSecureStorage.setMockInitialValues(Map.unmodifiable(storage));
    final client = BamDude(origin)
      ..access = 'a0'
      ..refresh = 'r0';
    addTearDown(client.close);
    bindSession(client, 'one');
    await client.synchronizeRenewal!(() async {
      client.access = 'a1';
      client.refresh = 'r1';
    });
    expect(client.retrySessionWrite, isNotNull);
    await client.synchronizeRenewal!(() async {
      expect(client.refresh, 'r1');
      client.access = 'a2';
      client.refresh = 'r2';
    });
    FlutterSecureStorage.setMockInitialValues(storage);
    await client.retrySessionWrite!();
    expect((await readSession())!['refresh'], 'r2');
    expect(client.retrySessionWrite, isNull);
  });
  test(
    'Restored clients share one rotation and cannot revive a forgotten session',
    () async {
      const origin = 'https://example.invalid';
      FlutterSecureStorage.setMockInitialValues({
        sessionKey: jsonEncode({
          'server': origin,
          'access': 'old',
          'refresh': 'old-refresh',
        }),
      });
      final id = (await restoreSession())!['id'] as String;
      expect((await restoreSession())!['id'], id);
      final clients = List.generate(
        2,
        (_) => BamDude(origin)
          ..access = 'old'
          ..refresh = 'old-refresh',
      );
      var calls = 0;
      for (final api in clients) {
        bindSession(api, id);
        addTearDown(api.close);
      }
      await Future.wait([
        for (final api in clients)
          api.synchronizeRenewal!(() async {
            calls++;
            await Future<void>.delayed(Duration.zero);
            api.access = 'new';
            api.refresh = 'new-refresh';
          }),
      ]);
      expect(calls, 1);
      expect(clients.last.access, 'new');
      expect((await readSession())!['refresh'], 'new-refresh');
      await forgetSession();
      await expectLater(
        clients.first.synchronizeRenewal!(() async {
          calls++;
        }),
        throwsA(isA<FarmError>()),
      );
      expect(calls, 1);
      expect(await readSession(), isNull);
    },
  );
}
