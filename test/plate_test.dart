import 'package:bamdude_mobile/language.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/plate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'Clear warnings distinguish stock entries from previously booked pieces',
    () {
      final initial = language.value;
      addTearDown(() => language.value = initial);
      language.value = const Locale('en');
      expect(PlateClearResult.fromJson({}).warning, isEmpty);
      final legacy = PlateClearResult.fromJson({'ledger_refused_parts': 2});
      expect(legacy.warning, contains('stock entries: 2'));
      expect(legacy.warning, isNot(contains('pieces')));
      final both = PlateClearResult.fromJson({
        'ledger_refused_parts': 2,
        'defects_already_used': 7,
      });
      expect(both.warning, contains('stock entries: 2'));
      expect(both.warning, contains('stock: 7'));
      expect(
        PlateClearResult.fromJson({'defects_already_used': 1}).hasWarning,
        isTrue,
      );
    },
  );
  test('A plate answer identifies the held run, including mixed parts', () {
    final p = demoPlates['A1Mini-4']!;
    expect(p.answer([0, 2]), {
      'expected_archive_id': 104,
      'expected_gate_token': 'demo-4',
      'defects': {
        'parts': [
          {'id': 1, 'defective': 0},
          {'id': 2, 'defective': 2},
        ],
      },
    });
    expect(() => p.answer([0, 5]), throwsRangeError);
    expect(() => p.answer([-1, 0]), throwsRangeError);
    expect(() => p.answer([1]), throwsArgumentError);
  });
  test('No grading, explicit zero, and full loss are distinct', () {
    final p = demoPlates['P1S-1']!;
    expect(p.answer(null).containsKey('defects'), isFalse);
    expect(p.answer([0])['defects'], {'defective_count': 0});
    expect(p.answer([6])['defects'], {'defective_count': 6});
    for (final q in [
      const WaitingPrint(
        archiveId: 1,
        name: 'Test',
        quantity: 1,
        unchecked: false,
      ),
      const WaitingPrint(
        archiveId: 2,
        name: 'Test',
        quantity: 1,
        unchecked: true,
        calibration: true,
      ),
      const WaitingPrint(
        archiveId: 3,
        name: 'Test',
        quantity: 1,
        unchecked: true,
        status: 'failed',
      ),
    ]) {
      expect(() => q.answer([0]), throwsArgumentError);
      expect(q.answer(null), {'expected_archive_id': q.archiveId});
    }
  });
  for (final width in [320.0, 390.0, 768.0, 1024.0]) {
    testWidgets('Review and stale state at $width', (t) async {
      await t.binding.setSurfaceSize(Size(width, width == 320 ? 568 : 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(const FarmApp());
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('Онлайн'));
      expect(
        t
            .widget<FilledButton>(find.byKey(const ValueKey('A1Mini-4')))
            .onPressed,
        isNull,
      );
      await tap(find.text('Офлайн').first);
      await tap(find.byKey(const ValueKey('A1Mini-4')));
      await tap(find.byKey(const ValueKey('plus-1')));
      expect(find.text('Годних 11 · Брак 1'), findsOneWidget);
      await tap(find.text('Стіл A1Mini-4 очищено'));
      expect(find.text('A1Mini-4 · Стіл очищено'), findsOneWidget);
      await tap(find.byKey(const ValueKey('P1S-1')));
      await tap(find.text('Весь брак'));
      expect(find.text('Годних 0 · Брак 6'), findsOneWidget);
      await tap(find.text('Усе годне'));
      await tap(find.text('Стіл P1S-1 очищено'));
      expect(find.text('Годних 6 · Брак 0'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
