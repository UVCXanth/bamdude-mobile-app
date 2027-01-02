# BamDude Mobile

A companion for operators of [BamDude](https://github.com/kainpl/bamdude) print farms. Check the next printer to finish, walk the ready plates, record defects, and see what is still missing from an order. Built with Flutter for Android, iPhone and iPad. Unofficial project.

[Українською](#українською) · [iOS setup](docs/ios.md) · [Operator guide in Ukrainian](docs/operator.md)

<p>
  <img src="docs/screenshots/farm.png" width="290" alt="Farm overview with 19 demo printers and four plates ready to collect">
  <img src="docs/screenshots/dispatch.png" width="290" alt="Demo order with 40 issued, 32 available and 28 missing">
</p>

## License

The app's source code is licensed under the [MIT License](LICENSE).
The two [demo screenshots](docs/screenshots/) are licensed separately under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). See the [ready-to-use credit](docs/screenshots/README.md).

## Dispatches (preview)

In Orders → Stock, use Issue or Shipment beside a product or part. Enter the actual quantity for this batch. BamDude uses reserved units first and receives any missing ready units in the same transaction as the issue. No separate receipt is needed. Kits still require assembly.

For a product with confirmed surplus, entering more than the remaining plan first increases that line by the difference. For linked orders, sign in as the DrukArmy request owner. Keep the app open while BamDude confirms the increased take (about a minute). The plan is a separate change and can persist if you stop or dispatch fails. Check the order and the take before retrying.

Shipment requires a BamDude user session and a server with the [shipping changes](https://github.com/kainpl/bamdude/pull/186). Choose identical or mixed boxes, attach DrukArmy photos to eligible orders and review the estimate before booking where enabled. Set the Nova Poshta key in the BamDude web UI. The phone talks only to BamDude.

In **0.8.14**, retry a refused waybill from the saved dispatch on a compatible server. Confirm a Bridge printer for all available Nova Poshta markings or a single box.

In **0.8.13**, supported servers show the declared value for the whole waybill. Edit it for one shipment without changing the origin. The delivery price is separate.

Custom boxes in **0.8.12** have editable default names. Clearing the name of a one-off box keeps the suggested name. If you save the size, enter a name or keep the suggested one. A message above each disabled action tells you what to check next.

For shipments, enter dimensions in centimetres and gross weight per box in kilograms, using a comma or a decimal point. Include the packaging in the weight. For linked orders, review the DrukArmy recipient and the editable sticker heading for the whole batch. If sync is paused, tap **Fill from DrukArmy** to fetch the recipient. When you turn on waybill creation, the app looks for the city, pickup point, recipient and phone through BamDude. Review each suggested match. Tap a field to choose manually if the results are ambiguous, a page is full or the lookup fails. The quote updates after you finish editing the shipment. Creating a waybill still requires your confirmation.

Photos upload to the order immediately and stay there if you cancel. After a lost response, check Dispatch notes & labels before trying again. Each print rule requires an explicit action. The system share sheet can transfer private address labels to other apps. A Bridge queue acknowledgement does not confirm physical printing.

## Try it

On a printer with built-in auto-stock enabled, **Fitted a new spool** appears beside eligible inputs. Verify the group, weight and input before confirming. The app checks the assigned spool and reports whether its profile was sent or queued for later. If the slot or stock changed, it refreshes the assignment without taking another reel. A deferred profile needs no second confirmation. Resume printing separately. This requires the server's next-full API. Older servers keep the manual picker.

Select **Explore demo** on the sign-in screen for a sample farm. For a live connection, enter your BamDude server address and use your account or an API key. Use trusted HTTPS. HTTP requires explicit consent on a trusted private network and transmits credentials in clear text. Choose English or Ukrainian on the sign-in screen or in settings. Server data such as file names and notes keeps its original language.

- **Rounds** follow your rack order. Check the printer and physically clear the plate before confirming. Clearing it may start another print.
- **Tailscale** addresses in `100.64.0.0/10` work with the same explicit HTTP confirmation. Providers also use this range for CGNAT. Verify your VPN and destination before trusting it.
- **Printer controls** include queue actions, camera snapshots, and skipping a failed object on compatible plates. Check the active job before skipping. The server may switch jobs between the last check and the command.
- **Swap Mode** can change the plate automatically. Direct queues use the operator's saved swap choices for the printer model, or the web defaults (start and change plate) when no personal profile is saved. AutoQueue uses server settings. If BamDude cannot determine whether the file already swaps plates, check the source in BamDude before retrying.
- **Orders** show production and dispatch separately. Green means issued, blue means available, and grey means missing on the dispatch bar. Held units are part of availability.
- **Whole-box recount** requires server support. Count the received and loose parts for this order together. Exclude parts reserved from free stock. Review the difference and give a reason. If the network times out, check the journal before trying again.

Android background checks are periodic. The optional [iOS Live Activity](docs/apple-activity.md) shows a snapshot and marks stale data. Availability of actions depends on server version and account permissions.

## Build and test

Version **0.8.14+21** uses Flutter 3.50.4 and Dart 3.14.4. Start with the [Flutter setup guide](https://docs.flutter.dev/get-started/install). The Android build used JDK 21.

```sh
git clone https://github.com/UVCXanth/bamdude-mobile-app.git
cd bamdude-mobile-app
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64
```

The default Android configuration signs local builds with the developer's debug key. Configure your own release signing before distributing builds. Keep keys and server credentials out of Git. For Apple devices, see [building with Xcode](docs/ios.md).

Run the simulated operator workflow on a dedicated Android emulator with `flutter test integration_test/operator_test.dart -d <emulator-id>`. Add `--dart-define=DEMO_EN=true` for English. The fixture uses synthetic printers and orders. Edit translations in `lib/l10n/app_en.arb` and `lib/l10n/app_uk.arb`, then run `flutter gen-l10n`.

## Українською

Код застосунку поширюється за [ліцензією MIT](LICENSE), а [демонстраційні знімки екрана](docs/screenshots/) — за [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

Для HTTP через Tailscale (`100.64.0.0/10`) перевірте VPN і адресу сервера, перш ніж підтвердити довіру до мережі. Ці адреси також використовують провайдери для CGNAT.

У режимі Swap Mode пряма черга враховує збережені налаштування оператора для моделі принтера. Без особистого профілю застосунок запитує стандартні макроси старту й заміни столу. Авточергою керує сервер.

**BamDude Mobile** допомагає оператору ферми обійти готові принтери, позначити брак, перевірити черги й камери та звірити залишки замовлень. Натисніть **Переглянути демо**, щоб спробувати застосунок без сервера.

Для роботи з фермою вкажіть адресу BamDude та увійдіть за допомогою облікового запису або ключа API. Виберіть мову на екрані входу або в налаштуваннях. Для підключення використовуйте HTTPS. Перед підтвердженням зняття друку фізично очистіть стіл — наступний друк може початися автоматично.

У замовленні верхня смуга показує готовність. На смузі видачі зеленим позначено видане, блакитним — доступне до видачі, сірим — нестачу. Для перерахунку всієї коробки потрібна підтримка сервера. Окремо перевірте деталі, зарезервовані з вільного складу.

У **0.8.14** після відмови Нової пошти можна повторити створення ТТН з наявної видачі на сумісному сервері. Для друку через Bridge виберіть усі місця або одну коробку.

У **0.8.13** з оновленим сервером оголошена вартість стосується всієї ТТН. Суму для окремого відправлення можна змінити, збережені налаштування залишаться без змін. Тариф показано окремо.

У **0.8.12** застосунок пропонує назву для кожної своєї коробки. Її можна змінити. Якщо стерти назву разової коробки, застосунок використає запропоновану. Для збереження розміру залиште цю назву або введіть власну. Над неактивною кнопкою видно, чого бракує.

Розміри коробки вводьте в сантиметрах, а брутто однієї коробки разом із пакуванням у кілограмах. Для дробової частини підійде кома або крапка. Перевірте дані одержувача з ДрукАрмії та опис вмісту для всієї партії. Якщо синхронізацію призупинено, натисніть **Заповнити з ДрукАрмії**. Коли ви вмикаєте створення ТТН, застосунок шукає місто, відділення чи поштомат, одержувача й контакт через BamDude. Перевірте кожний запропонований збіг. Якщо збігів кілька, сторінку заповнено або пошук не спрацював, натисніть на поле й виберіть варіант вручну. Тариф оновлюється після зміни даних. ТТН буде створено лише після підтвердження.

[Робота зі зміною](docs/operator.md) · [Збірка для iPhone та iPad](docs/ios.md) · [Live Activity](docs/apple-activity.md)
