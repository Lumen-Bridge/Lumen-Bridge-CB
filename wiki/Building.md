# Сборка и релиз

Все команды ниже выполняются в репозитории
[Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App) — там
лежат исходники приложения. Этот репозиторий содержит Colibri Control, вики и
мостик.

## Требования

- Flutter 3.47+ (CI использует 3.47.2) и Dart из Flutter;
- JDK 17+ и Android SDK (platform 36, build-tools 36) — для APK;
- Visual Studio с рабочей нагрузкой «Разработка классических приложений на
  C++» и Windows 10 SDK — для EXE;
- Inno Setup 6 — для локального Windows-установщика;
- clang, cmake, ninja, GTK 3 и libsecret — для Linux.

```bash
flutter pub get
flutter analyze
flutter test
```

## Версии и релизы

Форк использует схему `v<база>-<вид><часть><номер>`, например
`v2.5.0-FC1`:

```
v2.5.0-FC1
│      ││└─ номер обновления
│      │└── часть: C Colibri, R Relay, L LM Computer/MCP, B Bridge
│      └─── вид: T техническое, S безопасность, H hotfix,
│               P pre-release, F функция
└────────── базовая версия upstream
```

Новая база всегда важнее старой. Внутри одной базы новые теги сортируются
после старых `r`/`c`/`W`, поэтому обновление предлагается поверх c3.

Подготовить версию:

```bash
python3 tools/release_version.py bump \
  --base 2.5.0 --type F --area B --number 2
python3 tools/release_version.py check v2.5.0-FB2
```

`bump` обновляет `pubspec.yaml`, `lib/app_version.dart`, `VERSION` и
увеличивает Android build number. Затем:

```bash
git add -A
git commit -m "Release v2.5.0-FB2"
git tag v2.5.0-FB2
git push origin main --tags
```

Тег и команда `tools/release.sh <тег>` запускают workflow **Release** в том же
репозитории [Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App).
Он собирает APK, Windows-установщик, portable zip и Linux-архив, скачивает
официальный `lm-chat-universal.apk` из upstream, считает SHA-256 и публикует
GitHub Release. Исходники и версия остаются в App-репозитории.

Relay-бинарники собираются и публикуются отдельно в
[Lumen-Bridge-Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay).

## Что попадает в релиз

| Файл | Источник |
|---|---|
| `lumen-bridge-<версия>.apk` | сборка Lumen Bridge, подпись форка |
| `lm-chat-universal.apk` | официальный APK upstream, без изменений |
| `lumen-bridge-setup-<версия>.exe` | Windows-установщик Inno Setup |
| `lumen-bridge-windows-x64.zip` | Windows portable |
| `lumen-bridge-<версия>-linux-x64.tar.gz` | Linux-архив |
| `SHA256SUMS`, `SHA256SUMS-fork`, `update.json` | контрольные суммы и манифест |

Android-updater форка выбирает только `lumen-bridge-*.apk`. Официальный
`lm-chat-universal.apk` прикладывается для пользователей upstream и не
предлагается как обновление форка.

## Секреты

Android-секреты хранятся в **Lumen-Bridge-App** и обязательны для релиза:

| Секрет | Значение |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | keystore форка в base64 |
| `ANDROID_KEYSTORE_PASSWORD` | пароль хранилища |
| `ANDROID_KEY_ALIAS` | alias ключа |
| `ANDROID_KEY_PASSWORD` | пароль ключа |

Windows-установщик в CI собирается без подписи Authenticode. Для
автоматического обновления Windows его нужно подписывать отдельно; секреты
подписи в текущий workflow не входят.

Base64 для keystore:

```bash
base64 -w0 android/app/release.jks
```

## APK

```bash
flutter build apk --release
flutter build apk --release --split-per-abi
```

Готовые файлы: `build/app/outputs/flutter-apk/`. Для публикации нужны
`android/key.properties` и постоянный keystore.

В `android/gradle.properties` включено
`force-version-code-ignoring-abi=true`: universal и split APK получают один
`versionCode`. Без этого split-сборки используют `1000 × ABI + build`, и
universal-APK воспринимается как понижение версии.

## Windows (вручную)

```powershell
.\tools\build_windows_installer.ps1
```

Результат: `dist/lumen-bridge-setup-<версия>.exe`. В обычном релизе этот файл
собирает CI Lumen-Bridge-App; локальная сборка нужна для проверки или подписи.

## Linux

```bash
flutter build linux --release
tar -czf "dist/lumen-bridge-$(cat VERSION)-linux-x64.tar.gz" \
  -C build/linux/x64/release/bundle .
```

## Версия и versionCode

`tools/release_version.py` хранит версию в трёх местах:

```yaml
# pubspec.yaml
version: 2.5.0-FC1+5008
```

```dart
// lib/app_version.dart
const String appVersionLabel = '2.5.0-FC1';
```

```
VERSION
```

Меняйте их только через `python3 tools/release_version.py bump` или `set`.
Build-номер нужен Android для установки новой сборки и не участвует в
сравнении обновлений: там сравниваются база, вид, часть и номер.

## CI

| Workflow | Что делает |
|---|---|
| `CI` | `dart format`, `flutter analyze`, тесты, сборка debug APK |
| `Release` | сборка и публикация релиза по тегу |
| `Relay` | форматирование, vet и тесты relay/agent |
| `Secret scan` | gitleaks |
| `CodeQL` | анализ Python-скриптов |
| `Security` | OSV-скан зависимостей, dependency review, SBOM |

Секреты (`key.properties`, keystore, сертификаты) в репозиторий не попадают.
