import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/generated/app_localizations.dart';
export 'l10n/generated/app_localizations.dart' show AppLocalizations;

const _key = 'bamdude.language';
const _storage = FlutterSecureStorage();
final language = ValueNotifier(const Locale('uk'));
final _messages = {
  for (final locale in AppLocalizations.supportedLocales)
    locale: lookupAppLocalizations(locale),
};
// Keep persisted event signatures compatible with the original Ukrainian app.
AppLocalizations get signatureMessages => _messages[const Locale('uk')]!;
AppLocalizations get tr => _messages[language.value]!;

Future<void> restoreLanguage() async {
  String? saved;
  try {
    saved = await _storage.read(key: _key);
  } catch (_) {
    // The secure store may be locked when Android starts a background task.
  }
  final device = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  language.value = Locale(switch (saved) {
    'en' => 'en',
    'uk' => 'uk',
    _ => device == 'uk' ? 'uk' : 'en',
  });
}

class LanguageMenu extends StatelessWidget {
  const LanguageMenu({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: language,
    builder: (context, value, _) => DropdownButton<Locale>(
      value: value,
      isExpanded: true,
      icon: const Icon(Icons.language),
      items: const [
        DropdownMenuItem(value: Locale('uk'), child: Text('Українська')),
        DropdownMenuItem(value: Locale('en'), child: Text('English')),
      ],
      onChanged: (locale) async {
        if (locale == null || locale == value) return;
        language.value = locale;
        try {
          await _storage.write(key: _key, value: locale.languageCode);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr.msgLanguageChangedForThisSessionOnly)),
            );
          }
        }
      },
    ),
  );
}
