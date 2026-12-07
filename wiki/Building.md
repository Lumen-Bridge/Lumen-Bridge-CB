# Сборка и релиз

## Требования

- Flutter 3.47+, Dart из состава Flutter;
- JDK 17+, Android SDK (platform 36, build-tools 36) — для APK;
- Visual Studio с рабочей нагрузкой «Разработка классических приложений на C++»
  и Windows 10 SDK — для EXE;
- Inno Setup 6 — для установщика.

```bash
flutter pub get
flutter analyze
flutter test
```

## APK

```bash
flutter build apk --release
```

Результат: `build/app/outputs/flutter-apk/app-release.apk`.

Компактные сборки:

```bash
flutter build apk --release --split-per-abi
```

- `app-arm64-v8a-release.apk` — современные телефоны;
- `app-armeabi-v7a-release.apk` — старые 32-битные устройства;
- `app-x86_64-release.apk` — эмуляторы.

### Подпись

1. Создайте keystore (один раз, храните вне репозитория):

   ```bash
   keytool -genkeypair -v -keystore keystore.jks -keyalg RSA -keysize 2048 \
     -validity 10000 -alias lm-chat
   ```

2. Скопируйте `android/key.properties.example` в `android/key.properties` и
   заполните `storePassword`, `keyPassword`, `keyAlias`, `storeFile`.
3. Соберите APK.

Без `key.properties` release-сборка **завершается ошибкой**. Для локальной
проверки можно разрешить debug-подпись:

```bash
LMCHAT_ALLOW_DEBUG_SIGNING=1 flutter build apk --release
```

Debug-ключ не годится для публичного релиза и не совместим с release-подписью.

## Windows

```bash
flutter build windows --release
```

Комплект: `build/windows/x64/runner/Release/`. Рядом с `lm_chat.exe` должны
лежать DLL и каталог `data/`.

Установщик:

```powershell
.\tools\build_windows_installer.ps1
```

Скрипт берёт версию из `pubspec.yaml`, собирает release и компилирует
`installer\lm_chat.iss`. Результат: `dist/lm-chat-setup-<версия>.exe`.

Подпись (для автообновления обязательна):

```powershell
$env:LMCHAT_SIGN_CERT="<sha1 сертификата>"
$env:LMCHAT_WINDOWS_PUBLISHER="<часть Subject сертификата>"
.\tools\build_windows_installer.ps1
```

Скрипт подписывает EXE через `signtool` с timestamp и передаёт издателя в
`--dart-define`, чтобы автообновление принимало только этот сертификат. Без
`LMCHAT_WINDOWS_PUBLISHER` подписанная сборка не собирается. Без подписи
установщик запускается только вручную — автообновление его отклонит.

## Версия

Версия и build-номер задаются в `pubspec.yaml`:

```yaml
version: 2.2.0+5001
```

Приложение сравнивает с текущей версией тег релиза (`v2.2.0`). Build-номер в
сравнении обновлений не участвует, но нужен Android для установки новой сборки.

В `android/gradle.properties` включено `force-version-code-ignoring-abi=true`:
universal и split APK используют один `versionCode`. Без этого split-сборки
получают `1000 × ABI + build`, и universal-APK воспринимается как понижение
версии — установщик пишет «Пакет недействителен».

## Автоматический релиз

Тег `vX.Y.Z` запускает workflow `Release`. Он:

1. проверяет, что тег, `version` в `pubspec.yaml` и `appVersionLabel`
   совпадают;
2. запускает `dart format`, `flutter analyze`, Flutter-тесты и self-tests
   мостика;
3. собирает Windows-установщик и portable zip;
4. собирает universal и split APK из release-keystore;
5. собирает relay/agent и прикладывает deploy-скрипты;
6. считает `SHA256SUMS` и создаёт GitHub Release.

Тело релиза берётся из `release-notes/vX.Y.Z.md`. Если файла нет, GitHub
генерирует заметки из коммитов.

### Секреты

Android — обязательны:

| Секрет | Значение |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | keystore в base64 |
| `ANDROID_KEYSTORE_PASSWORD` | пароль хранилища |
| `ANDROID_KEY_ALIAS` | alias ключа |
| `ANDROID_KEY_PASSWORD` | пароль ключа |

Windows — опционально:

| Секрет | Значение |
|---|---|
| `WINDOWS_PFX_BASE64` | PFX с приватным ключом в base64 |
| `WINDOWS_PFX_PASSWORD` | пароль PFX |
| `WINDOWS_PUBLISHER` | Subject сертификата; без него берётся из PFX |
| `WINDOWS_SIGN_CERT` | SHA-1 thumbprint для runner, где сертификат уже установлен |

Без Windows-секретов установщик собирается неподписанным — как и при
локальной сборке.

Base64 для keystore:

```bash
base64 -w0 android/app/release.jks
```

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes('release.jks'))
```

## Чек-лист релиза

1. Обновить `version` в `pubspec.yaml` и `appVersionLabel` в
   `lib/app_version.dart`.
2. Добавить `release-notes/vX.Y.Z.md`.
3. Локально прогнать `flutter analyze` и `flutter test`.
4. Отправить изменения в `main` и дождаться зелёного CI.
5. Поставить тег `vX.Y.Z` и отправить его: `git push origin vX.Y.Z`.
6. Дождаться workflow `Release`, проверить ассеты и `SHA256SUMS`.
7. Проверить установку APK поверх предыдущей версии и обновление Windows.

Если workflow недоступен, сборка вручную описана в разделах выше: APK,
Windows и версии.

## CI

| Workflow | Что делает |
|---|---|
| `CI` | `dart format`, `flutter analyze`, тесты, сборка debug APK |
| `Release` | сборка и публикация релиза по тегу |
| `Relay` | форматирование, vet и тесты relay/agent |
| `Secret scan` | gitleaks |
| `CodeQL` | анализ Python (скрипты мостика) |
| `Security` | OSV-скан зависимостей, dependency review, SBOM |

Секреты (`key.properties`, keystore, сертификаты) в репозиторий не попадают.
Для CI-сборки с подписью используйте GitHub Secrets, а не файлы в репозитории.
