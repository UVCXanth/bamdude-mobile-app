import 'dart:convert';
import 'dart:typed_data';

import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/cameras.dart';
import 'package:bamdude_mobile/language.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Json row(int id) => {
  'id': id,
  'name': 'A1-$id',
  'connected': true,
  'connector_identity': 'serial-$id',
  'state': id == 2 ? 'IDLE' : 'RUNNING',
  'current_archive_id': 91,
  'subtask_name': 'Друк деталей',
  'printable_objects_count': 3,
  'skip_objects_supported': true,
};

class _Api extends BamDude {
  _Api() : super('https://test.invalid');
  final frames = <int>[];
  final writes = <List<int>>[];
  Json status = row(1);
  bool acknowledge = false;
  Uint8List? image;
  String label = 'Кришка';

  @override
  Future<Uint8List> picture(
    int id,
    String? identity, {
    required bool camera,
  }) async {
    expect(identity, 'serial-$id');
    expect(camera, isTrue);
    frames.add(id);
    throw const FarmError('Камера недоступна');
  }

  @override
  Future<List<Json>> statuses(List<int> ids) async => [status];
  @override
  Future<Uint8List> plateTop(int id, String identity) async => image!;
  @override
  Future<dynamic> readPath(String path, {String? identity}) async {
    expect(path, 'printers/1/print/objects');
    expect(identity, 'serial-1');
    final skipped = acknowledge && writes.isNotEmpty;
    return {
      'is_printing': true,
      'total': 3,
      'positions_approximate': image == null,
      'skipped_count': skipped ? 2 : 1,
      'objects': [
        {
          'id': 12,
          'name': label,
          'skipped': skipped,
          'x': 1,
          'y': 2,
          'marker': {'x': 25, 'y': 75},
        },
        {'id': 4, 'name': 'Корпус', 'skipped': false},
        {'id': 97, 'name': 'Стінка', 'skipped': true},
      ],
    };
  }

  @override
  Future<dynamic> postIds(
    String path,
    List<int> ids, {
    required String identity,
    required bool Function() active,
  }) async {
    expect(active(), isTrue);
    expect(identity, 'serial-1');
    expect(path, 'printers/1/print/skip-objects');
    writes.add(ids);
    return {'success': true, 'skipped_objects': ids};
  }
}

Future<void> _wall(
  WidgetTester t,
  _Api api,
  ValueNotifier<bool> fresh, {
  int n = 1,
  String? state,
  double width = 360,
  ValueChanged<Json>? open,
}) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await t.binding.setSurfaceSize(Size(width, 820));
  addTearDown(() => t.binding.setSurfaceSize(null));
  addTearDown(api.close);
  await t.pumpWidget(
    FarmApp(
      home: Scaffold(
        body: CameraWall(
          api: api,
          rows: [
            for (var i = 1; i <= n; i++) {...row(i), 'state': ?state},
          ],
          fresh: fresh,
          openPrinter: open ?? (_) {},
        ),
      ),
    ),
  );
  await t.pump(const Duration(seconds: 2));
}

void main() {
  for (final state in ['ERROR', 'FAILED']) {
    testWidgets('Camera wall marks $state as failed', (t) async {
      await _wall(t, _Api(), ValueNotifier(true), state: state);
      expect(t.widget<Text>(find.text(tr.msgFailed)).style?.color, amber);
      await t.pumpWidget(const SizedBox());
    });
  }
  for (final width in [320.0, 820.0, 1100.0]) {
    testWidgets('Camera wall bounds polling and pages at $width', (t) async {
      final api = _Api();
      final fresh = ValueNotifier(true);
      int? opened;
      await _wall(
        t,
        api,
        fresh,
        width: width,
        n: 8,
        open: (p) => opened = p['id'],
      );
      final count = width == 320
          ? 2
          : width == 820
          ? 4
          : 6;
      expect(api.frames, [for (int i = 1; i <= count; i++) i]);
      await t.tap(find.text('A1-1'));
      expect(opened, 1);
      await t.tap(find.byTooltip('Наступна сторінка'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 2));
      expect(api.frames.last, (count * 2).clamp(1, 8));
      await t.tap(find.text('У друці'));
      await t.pumpAndSettle();
      expect(find.text('A1-2'), findsNothing);
      expect(find.text('A1-1'), findsOneWidget);
      fresh.value = false;
      await t.pump();
      api.frames.clear();
      await t.pump(const Duration(minutes: 1));
      expect(api.frames, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('Camera polling suspends and resumes with app', (t) async {
    final api = _Api();
    await _wall(t, api, ValueNotifier(true));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 40));
    expect(api.frames, [1]);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(seconds: 1));
    expect(api.frames, [1, 1]);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Server marker uses percentages of the image and printer ID', (
    t,
  ) async {
    final api = _Api()
      ..image = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
    await _wall(t, api, ValueNotifier(true));
    await t.runAsync(
      () => precacheImage(
        MemoryImage(api.image!),
        t.element(find.byType(CameraWall)),
      ),
    );
    await t.tap(find.text('Виключити'));
    await t.pumpAndSettle();
    final box = t.getRect(find.byType(InteractiveViewer));
    final marker = box.topLeft + Offset(box.width * .25, box.height * .75);
    expect(t.getCenter(find.text('12')), marker);
    await t.tapAt(marker);
    await t.pumpAndSettle();
    expect(find.text('Виключити деталь №12?'), findsOneWidget);
    await t.pump(const Duration(seconds: 40));
    expect(api.frames, [1]);
    expect(api.writes, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Unsupported slicing cannot issue a skip', (t) async {
    final api = _Api();
    api.status['skip_objects_supported'] = false;
    await _wall(t, api, ValueNotifier(true));
    await t.tap(find.text('Виключити'));
    await t.pumpAndSettle();
    expect(find.textContaining('Перевірте маркування'), findsOneWidget);
    expect(find.text('Кришка'), findsNothing);
    expect(api.writes, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });
  for (final scenario in [
    'cancel',
    'job',
    'plate',
    'stale',
    'confirmed',
    'pending',
  ]) {
    testWidgets('Skip by ID · $scenario', (t) async {
      final api = _Api();
      final fresh = ValueNotifier(true);
      await _wall(t, api, fresh);
      await t.tap(find.text('Виключити'));
      await t.pumpAndSettle();
      expect(find.textContaining('Точної карти немає'), findsOneWidget);
      await t.tap(find.text('Стінка'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await t.tap(find.text('Кришка'));
      await t.pumpAndSettle();
      expect(api.writes, isEmpty);
      if (scenario == 'job') api.status['current_archive_id'] = 92;
      if (scenario == 'plate') api.label = 'Зміна';
      if (scenario == 'stale') fresh.value = false;
      api.acknowledge = scenario == 'confirmed';
      await t.tap(find.text(scenario == 'cancel' ? 'Назад' : 'Виключити №12'));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      if (['confirmed', 'pending'].contains(scenario)) {
        expect(api.writes, [
          [12],
        ]);
        expect(
          find.textContaining(
            api.acknowledge ? 'Принтер підтвердив' : 'ще не підтверджено',
          ),
          findsOneWidget,
        );
      } else {
        expect(api.writes, isEmpty);
      }
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
