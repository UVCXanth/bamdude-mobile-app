# Build for iPhone or iPad

The Runner target supports iOS 15 and newer. Use a Mac with a compatible Xcode installation and the [Flutter iOS toolchain](https://docs.flutter.dev/platform-integration/ios/setup).

1. Clone this repository and run the commands below at its root.
2. Open Runner in Xcode. Select your development team and a unique bundle identifier under Signing & Capabilities. Keep these settings local.
3. Select your device, pair it and enable Developer Mode when required. Run Runner. For a standalone build use `flutter run --release -d <device-id>`.
4. First try the demo. For a local server, grant Local Network access. Prefer HTTPS with a trusted certificate. Camera access is used for QR scanning.

```sh
flutter doctor -v
flutter pub get
flutter build ios --simulator --debug
open ios/Runner.xcworkspace
```

[Live Activity and Dynamic Island](apple-activity.md) are optional. The extension needs a separate signing identity for its bundle ID. Verify the baseline app first.

## Українською

Встановіть Flutter та Xcode на Mac. Виконайте команди вище й відкрийте Runner у Xcode. Оберіть команду підпису та власний ідентифікатор пакета. Підключіть iPhone або iPad, за потреби увімкніть режим розробника та запустіть Runner. Почніть із деморежиму. Для підключення до локального сервера дозвольте доступ до локальної мережі. Налаштування підпису залишайте на своєму Mac.
