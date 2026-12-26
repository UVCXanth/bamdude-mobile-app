import 'dart:async';

import 'package:bamdude_mobile/actions.dart';

import 'package:bamdude_mobile/alerts.dart';
import 'package:bamdude_mobile/bamdude.dart';
import 'package:bamdude_mobile/live.dart';
import 'package:bamdude_mobile/plate.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/walk.dart';
import 'package:bamdude_mobile/language.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_test.dart' show PreviewServer;
import 'operator_test.dart' show WalkApi, printer;

class Replaced extends PreviewServer {
  bool replaced = false;
  @override
  Future<WaitingPrint> waiting(int id) async => replaced
      ? const WaitingPrint(
          archiveId: 99,
          gateToken: 'new',
          name: 'New',
          quantity: 1,
          unchecked: true,
        )
      : super.waiting(id);
}

class Slow extends WalkApi {
  final calls = <int>[];
  final first = Completer<List<Json>>();
  final pending = Completer<List<Json>>();
  @override
  Future<List<Json>> statuses(List<int> ids) {
    calls.add(ids.single);
    return calls.length == 1 ? first.future : pending.future;
  }
}

void main() {
  testWidgets('perform returns false when run throws', (t) async {
    bool? result;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpWidget(
      FarmApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                result = await perform(ctx, 'Check', 'Confirm', (_) async {
                  throw const FarmError('Mock rejected', 409);
                });
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.tap(find.text(tr.msgConfirm));
    await t.pumpAndSettle();
    expect(find.text('Mock rejected'), findsOneWidget);
    expect(result, false);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('Storage failure retains healthy printer data', (t) async {
    final server = PreviewServer();
    addTearDown(server.close);
    await t.pumpWidget(
      FarmApp(
        home: LiveFarm(
          api: server,
          interval: 20,
          save: (_) async {
            throw StateError('storage');
          },
          disconnect: () async {},
          onInterval: (_) {},
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('A1Mini-2'), findsOneWidget);
    expect(find.textContaining(tr.sessionStorageError), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Walk retains printer 2 after late response for printer 1', (
    t,
  ) async {
    final api = Slow();
    addTearDown(api.close);
    final rows = <Json>[
      for (int i = 1; i <= 3; i++)
        {...printer, 'id': i, 'name': 'P$i', 'connector_identity': 'fake$i'},
    ];
    final fresh = ValueNotifier(true);
    await t.pumpWidget(
      FarmApp(
        home: WalkPage(
          api: api,
          candidates: rows,
          current: (id) => rows[id - 1],
          fresh: fresh,
          record: (_) {},
        ),
      ),
    );
    fresh.value = false;
    await t.pump();
    fresh.value = true;
    await t.pump();
    await t.tap(find.text(tr.msgSkipPlate));
    await t.pump();
    expect(api.calls, [1, 2]);
    api.first.complete([rows.first]);
    await t.pump();
    expect(api.calls, [1, 2]);
    expect(api.writes, 0);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Individual plate preserves one defect after a transient poll failure',
    (t) async {
      await t.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final server = Replaced();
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
      await t.tap(find.text('Зняти друк').first);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('plus-1')));
      await t.pumpAndSettle();
      expect(find.textContaining('Брак 1'), findsOneWidget);
      server.stale = true;
      await t.pump(const Duration(seconds: 21));
      await t.pumpAndSettle();
      expect(find.text(tr.resumeDraft), findsOneWidget);
      server.stale = false;
      await t.pump(const Duration(seconds: 21));
      await t.pumpAndSettle();
      expect(find.textContaining('Брак 1'), findsOneWidget);
      expect(find.text(tr.msgNotGraded), findsNothing);
      for (final changed in [false, true]) {
        server.replaced = changed;
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await t.pump();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
        if (changed) {
          expect(
            find.text(tr.msgStatusChangedCloseAndReopenThePrint),
            findsOneWidget,
          );
        } else {
          expect(
            find.textContaining('\u0411\u0440\u0430\u043a 1'),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('plus-1')), findsOneWidget);
        }
      }
      expect(server.confirmed, 0);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('Walk keeps the inspection draft after a matching recheck', (
    t,
  ) async {
    final api = WalkApi();
    addTearDown(api.close);
    final fresh = ValueNotifier(true);
    await t.pumpWidget(
      FarmApp(
        home: WalkPage(
          api: api,
          candidates: const [printer],
          current: (_) => printer,
          fresh: fresh,
          record: (_) {},
        ),
      ),
    );
    await t.pumpAndSettle();
    final plus = find.byKey(const ValueKey('plus-0'));
    await t.ensureVisible(plus);
    await t.tap(plus);
    await t.pumpAndSettle();
    fresh.value = false;
    await t.pump();
    fresh.value = true;
    await t.pump();
    expect(plus, findsNothing);
    await t.tap(find.text(tr.msgCheckServerStatus));
    await t.pumpAndSettle();
    expect(find.text(tr.msgGoodDefects('1', '1')), findsOneWidget);
    expect(api.writes, 0);
  });
  test('X1 Carbon is an X1C even with a nozzle suffix', () {
    final file = {'embedded_printer': 'Bambu Lab X1 Carbon 0.4 nozzle'};
    expect(matchesModel(file, {'printer_model': 'X1C'}), isTrue);
    expect(matchesModel(file, {'printer_model': 'A1 Mini'}), isFalse);
    expect(profileConflict({...file, 'sliced_for_model': 'P1S'}), isTrue);
  });
  test('A new HMS code during pause is visible in the notification', () {
    expect(
      alertBody({
        'state': 'PAUSE',
        'hms_errors': [
          {'full_code': 'E1'},
        ],
      }),
      contains('E1'),
    );
  });
  test('REST and WS agree about new archive ID', () {
    final original = <String, dynamic>{
      'id': 1,
      'subtask_name': 'first',
      'current_archive_id': 1,
    };
    final fresh = {
      ...original,
      'subtask_name': 'second',
      'current_archive_id': 2,
    };
    final patch = mergeStatus(original, fresh);
    expect(patch['current_archive_id'], 2);
    expect(sameJob(fresh, patch), isTrue);
  });
  test('An embedded profile alone prevents selecting another model', () {
    expect(
      matchesModel(
        {'embedded_printer': 'P1S', 'sliced_for_model': null},
        {'printer_model': 'A1 Mini'},
      ),
      isFalse,
    );
  });
  test('Second HMS error within the same job produces its own alert', () async {
    final saved = <String, dynamic>{};
    final events = <int>[];
    for (final code in [0, 1, 2, 2]) {
      final row = <String, dynamic>{
        'id': 1,
        'state': 'RUNNING',
        'connected': true,
        'current_archive_id': 88,
        'hms_errors': [
          if (code != 0) {'full_code': 'E$code'},
        ],
      };
      await notifyPrinters(
        [row],
        saved,
        enabled: true,
        eta: 0,
        offline: true,
        persist: () async {},
        show: (p) async {
          events.add(code);
          return true;
        },
      );
    }
    expect(events, [1, 2]);
  });
  test('A single pause with WS then REST produces one alert', () async {
    final saved = <String, dynamic>{};
    final events = <int>[];
    final start = <String, dynamic>{
      'id': 1,
      'state': 'IDLE',
      'connected': true,
    };
    final end = {
      ...start,
      'state': 'PAUSE',
      'subtask_name': 'late',
      'current_archive_id': 2,
    };
    for (final row in [
      start,
      mergeStatus(start, {...end}..remove('current_archive_id')),
      end,
    ]) {
      await notifyPrinters(
        [row],
        saved,
        enabled: true,
        eta: 0,
        offline: true,
        persist: () async {},
        show: (p) async {
          events.add(p['id']);
          return true;
        },
      );
    }
    expect(events, [1]);
  });
}
