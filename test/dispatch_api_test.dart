import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bamdude_mobile/bamdude.dart';
import 'package:flutter_test/flutter_test.dart';

// Use a real loopback server in tests without weakening the private-LAN check.
class _Local extends Fake implements HttpClient {
  _Local(this.inner);
  final HttpClient inner;
  @override
  set connectionTimeout(Duration? d) => inner.connectionTimeout = d;
  @override
  set idleTimeout(Duration d) => inner.idleTimeout = d;
  @override
  set findProxy(String Function(Uri)? fn) => inner.findProxy = fn;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.host, '127.0.0.1');
    return inner.openUrl(method, url.replace(scheme: 'http'));
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

void main() {
  test('photo and PDF use the existing authenticated server and never follow a redirect', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final local = _Local(HttpClient());
    final api = HttpOverrides.runZoned(
      () => BamDude('https://127.0.0.1:${server.port}'),
      createHttpClient: (_) => local,
    )..access = 'mock';
    addTearDown(() async {
      api.close();
      await server.close(force: true);
    });
    final requests = <String>[];
    server.listen((r) async {
      requests.add(r.uri.path);
      expect(r.method, r.uri.path.endsWith('/expense') ? 'PUT' : 'POST');
      expect(r.headers.value('Authorization'), 'Bearer mock');
      if (r.uri.path.endsWith('/expense')) {
        final data = jsonDecode(await utf8.decoder.bind(r).join());
        expect(data, {'operation': 'test-operation', 'paid_uah': '0.00'});
        r.response.write('{"sender_kopecks":0}');
      } else if (r.uri.path.endsWith('/photos')) {
        final text = await utf8.decoder.bind(r).join();
        expect(r.headers.contentType!.mimeType, 'multipart/form-data');
        expect(text, contains('name="file"'));
        expect(text, contains('image-data'));
        r.response.write('{"id":7}');
      } else if (r.uri.path.contains('/issues/2/')) {
        await r.drain<void>();
        r.response.headers.contentType = ContentType('application', 'pdf');
        r.response.write('%PDF-test');
      } else {
        r.response.statusCode = 307;
        r.response.headers.set('location', '/forbidden');
      }
      await r.response.close();
    });
    final photo = await api.dispatchPhoto(
      1,
      Uint8List.fromList(utf8.encode('image-data')),
      () => true,
    );
    expect(photo['id'], 7);
    expect(
      utf8.decode(await api.dispatchSheet(2, {}, () => true)),
      '%PDF-test',
    );
    await expectLater(
      api.dispatchSheet(3, {}, () => true),
      throwsA(isA<FarmError>()),
    );
    final saved = await api.recordParcelExpense(
      2,
      'test-operation',
      '0.00',
      () => true,
    );
    expect(saved['sender_kopecks'], 0);
    expect(requests, [
      '/api/v1/drukarmy/orders/1/photos',
      '/api/v1/nova-poshta/issues/2/sheet.pdf',
      '/api/v1/nova-poshta/issues/3/sheet.pdf',
      '/api/v1/nova-poshta/issues/2/expense',
    ]);
  });
}
