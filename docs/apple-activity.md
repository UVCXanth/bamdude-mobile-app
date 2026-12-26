# Live Activity ферми на iPhone та iPad

Звичайна збірка **Runner** залишається на iOS 15. Ціль **AstraActivity** входить у проєкт Xcode, але за замовчуванням Runner її не збирає і не вбудовує. Для базового встановлення достатньо [інструкції iOS](ios.md). Для додаткової картки потрібен окремий підпис розширення. Перевірте його на своїй [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/). Збірку, підпис і відображення на пристрої потрібно перевірити на Mac.

## Що видно на заблокованому пристрої

Картка показує час останньої повної успішної звірки та кількість принтерів у групах «Друк», «Готово», «Увага» й «Офлайн». Вона не отримує назв файлів і принтерів, фото, адрес, облікових даних або команд керування. На сумісному iPhone компактна Dynamic Island показує кількість принтерів у групі «Друк». Значок пріоритетно сигналізує про проблеми, далі про готові вироби. Утримуйте острівець для розгортання. На iPad перевіряйте екран блокування.

Застосунок передає зведення тільки під час роботи на передньому плані. Через 90 секунд без оновлення ActivityKit позначає дані застарілими, картка приховує лічильники й пропонує відкрити застосунок. Фонового опитування й push немає. За відсутності друку, готових виробів і попереджень картка завершується. Після ручного закриття повторні опитування в поточній активній сесії її не відновлюють.

## Як увімкнути на Mac

1. З кореня репозиторію перевірте базову конфігурацію. Збережіть локальні зміни підпису й закрийте Xcode перед застосуванням патча. Патч підключає ціль до Runner й додає **Embed Foundation Extensions** перед **Run Script** відповідно до [інструкції Flutter](https://docs.flutter.dev/platform-integration/ios/app-extensions).

   ```sh
   git status -sb
   flutter pub get
   flutter analyze
   flutter test
   plutil -lint ios/Runner/Info.plist ios/AstraActivity/Info.plist
   flutter build ios --release --no-codesign
   test ! -d build/ios/iphoneos/Runner.app/PlugIns/AstraActivity.appex
   git apply --check ios/AstraActivity/embed.patch
   git apply ios/AstraActivity/embed.patch
   ```

2. Зупиніться на першій помилці. Якщо Xcode вже переформатував проєкт і патч не підходить, у **Runner → Build Phases** додайте **AstraActivity** у **Target Dependencies**, створіть **Copy Files** з назвою **Embed Foundation Extensions**, призначенням **PlugIns** і продуктом **AstraActivity.appex**, перемістіть вище **Run Script**. Не створюйте другу ціль або дубль фази.

3. Перевірте збірку з розширенням без підпису.

   ```sh
   xcodebuild -list -project ios/Runner.xcodeproj
   flutter build ios --release --no-codesign
   app=build/ios/iphoneos/Runner.app
   ext="$app/PlugIns/AstraActivity.appex"
   test -x "$ext/AstraActivity"
   plutil -extract NSSupportsLiveActivities raw "$app/Info.plist"
   plutil -extract NSExtension.NSExtensionPointIdentifier raw "$ext/Info.plist"
   open ios/Runner.xcworkspace
   ```

   Очікувані значення — `true` і `com.apple.widgetkit-extension`.

4. Для Runner й AstraActivity виберіть однакову Team та автоматичний підпис у всіх конфігураціях. Bundle Identifier розширення дорівнює поточному ідентифікатору Runner із суфіксом `.AstraActivity`. Не додавайте App Groups, Push Notifications або фонові режими. Запустіть **Runner** на пристрої через Xcode або `flutter run --release -d <device-id>`. Збережіть персональні налаштування локально.

5. На iPhone з iOS 16.2+ або iPad з підтримкою Live Activities дозвольте активності в системних налаштуваннях і ввімкніть опцію у застосунку. Дочекайтеся повної звірки на реальній фермі з наявним друком, попередженням чи готовим виробом. Не запускайте друк заради тесту. Перевірте лічильники, компактний та розгорнутий вигляд на сумісному iPhone, застарівання після 90 секунд у фоні, оновлення при поверненні, завершення після вимкнення чи виходу. Окремо перевірте системну заборону й звичайний Runner без розширення. Звірка ферми має продовжувати працювати.

## Повернення до базової збірки

Якщо додаткова ціль не підписується, закрийте Xcode й виконайте з кореня репозиторію

```sh
git apply -R --check ios/AstraActivity/embed.patch && git apply -R ios/AstraActivity/embed.patch
```

Якщо проєкт змінився, видаліть у Runner лише додану фазу вбудовування та залежність AstraActivity. Збережіть ідентифікатор і підпис Runner. Повторіть базову збірку та перевірку відсутності `AstraActivity.appex`.

## Вибір API

* [ActivityKit і WidgetKit](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) передають невелике зведення через `ActivityContent` з `staleDate`. Використано стандартний [канал Flutter для UIScene](https://docs.flutter.dev/release/breaking-changes/uiscenedelegate) і SwiftUI. Розширення не звертається до сервера.
* [live_activities](https://pub.dev/packages/live_activities) активно підтримується, але його інструкція для iOS потребує App Group і власного SwiftUI-розширення.
* Уже підключений [home_widget](https://docs.page/ABausG/home_widget/setup/ios) синхронізує дані на iOS через App Groups. Віджет домашнього екрана з даними ферми не додавався, щоб зберегти базову конфігурацію підпису.
