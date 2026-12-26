import 'package:bamdude_mobile/connect.dart';
import 'package:bamdude_mobile/main.dart';
import 'package:bamdude_mobile/language.dart';
import 'package:bamdude_mobile/alerts.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(() => language.value = const Locale('uk'));
  testWidgets(
    'language changes immediately, keeps entered server and restores after restart',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      language.value = const Locale('en');
      await t.pumpWidget(const FarmApp(home: Connect()));
      await t.pumpAndSettle();
      expect(find.text('Connect to farm'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'https://example.org');
      await t.tap(find.text('English'));
      await t.pumpAndSettle();
      await t.tap(find.text('Українська').last);
      await t.pumpAndSettle();
      expect(find.text('Підключення до ферми'), findsOneWidget);
      expect(find.text('https://example.org'), findsOneWidget);
      language.value = const Locale('en');
      await restoreLanguage();
      await t.pumpAndSettle();
      expect(language.value, const Locale('uk'));
    },
  );
  test('switching language does not retrigger an existing alert', () {
    final p = <String, dynamic>{'connected': true, 'state': 'PAUSE'};
    final original = operatorEvent(p, 10, true);
    language.value = const Locale('en');
    expect(operatorEvent(p, 10, true), isNot(original));
    expect(operatorEvent(p, 10, true, strings: signatureMessages), original);
  });
}
