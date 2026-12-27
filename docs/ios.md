# Build for iPhone or iPad

The Runner target supports iOS 15 and newer. Use a Mac with a compatible Xcode installation and the [Flutter iOS toolchain](https://docs.flutter.dev/platform-integration/ios/setup).

1. Clone this repository and run the commands below at its root.
2. Open Runner in Xcode. Under **Signing & Capabilities**, select your development team and enable automatic signing. For a first installation, use a unique bundle identifier. For an update, keep the same team and bundle identifier as the installed app and install over it to retain its data. Keep local signing settings out of Git. For command-line builds, pass your local settings with `xcodebuild -xcconfig /path/to/LocalSigning.xcconfig`.
3. Select your device, pair it and enable Developer Mode when required. Run Runner. For a standalone build use `flutter run --release -d <device-id>`.
4. First try the demo. For a local server, grant Local Network access. Prefer HTTPS with a trusted certificate. Camera access is used for QR scanning.

```sh
flutter doctor -v
flutter pub get
flutter build ios --simulator --debug
open ios/Runner.xcworkspace
```

[Live Activity and Dynamic Island](apple-activity.md) are optional. The extension has its own bundle identifier and provisioning profile and uses the same development team as Runner. Verify the baseline app first.

## Українською

Встановіть Flutter та Xcode на Mac. Виконайте команди вище й відкрийте Runner у Xcode. Оберіть команду підпису та власний ідентифікатор пакета. Підключіть iPhone або iPad, за потреби увімкніть режим розробника та запустіть Runner. Почніть із деморежиму. Для підключення до локального сервера дозвольте доступ до локальної мережі. Налаштування підпису залишайте на своєму Mac.
