# Lumen Bridge

[![CI](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/actions/workflows/ci.yml)
[![Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Lumen-Bridge/Lumen-Bridge-App?display_name=tag&sort=semver)](https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases/latest)
[![License](https://img.shields.io/github/license/Lumen-Bridge/Lumen-Bridge-CB)](LICENSE)

**Приватный клиент для LM Studio и OpenAI/Anthropic-совместимых API на Android,
Windows и Linux.** Локальный режим работает по домашней сети без облака и
аккаунтов; для внешних провайдеров нужен только API-ключ. Relay, удалённый
доступ и синхронизация между устройствами — по желанию.

Lumen Bridge вырос из **LM Chat** и поддерживает
[colibri](https://github.com/JustVugg/colibri), возобновляемые ответы через
relay и собственный экран обновлений.

| Репозиторий | Что внутри |
|---|---|
| **Lumen-Bridge-CB** | приложение, `colibri-control/`, исходники вики |
| [Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App) | релизы APK, EXE, Linux и `update.json` |
| [Lumen-Bridge-Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay) | relay, агент, deploy-скрипты |

Схема версий: `v2.5.0-FC4` — база `2.5.0`, вид `F` (функция), часть `C`
(Colibri), номер `4`. Виды: `T` техническое, `S` безопасность, `H` hotfix,
`P` pre-release, `F` функция. Части: `C` Colibri, `R` relay,
`L` LM Computer/MCP, `B` Bridge.

Написан на Flutter. Плагин для доступа модели к компьютеру:
[lm-computer](https://github.com/creator-mine/lm-computer).

[Скачать](https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases/latest) ·
[Вики](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki) ·
[Issues](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/issues)

## Возможности

### Чаты и генерация

- Стриминг ответов (SSE), индикатор набора, живая статистика и кнопка «Стоп».
- Варианты ответа: `‹ ›` под сообщением, список всех вариантов, ручное
  редактирование ответа и пометка «изменено».
- Ветки диалога: отдельный чат с копией истории до выбранного сообщения.
- Перегенерация первого ответа и ответа в ветке без потери старых вариантов.
- Продолжение готового ответа с места остановки; частичный текст сохраняется
  при обрыве.
- Генерация в фоне: foreground-сервис Android и задания на мостике `lms`.
  Ответ доживает до сворачивания, потери сети и перезапуска приложения;
  long-poll продолжается с последнего `jobSeq`, ответы `502/503/504` и обрывы
  повторяются до 10 минут.
- Несколько чатов могут генерировать ответы одновременно.
- Markdown: заголовки, списки, таблицы, цитаты, подсветка кода и копирование
  блоков.
- Блок «Размышления» для reasoning-моделей (`reasoning_content`).
- Изображения для vision-моделей: до 4 картинок на сообщение, просмотр и
  сохранение в истории.
- Голосовой ввод: микрофон в поле сообщения, распознавание на телефоне, язык
  следует языку интерфейса.
- Поиск по чатам и сообщениям, закрепление, архив, ручной порядок, массовое
  закрепление, архивирование и удаление.
- У каждого чата свой черновик: текст, позиция курсора и неотправленные
  изображения сохраняются при переключении.
- Экспорт и импорт: JSON или Markdown, все чаты, текущий или выбранные
  сообщения; можно исключить размышления, статистику и вложения.

### Модели и запуск

- Выбор модели из `/api/v1/models` с метаданными: параметры, квантование,
  максимальный контекст, размер и отметка «в памяти».
- Настройки запуска: контекстное окно, загрузка по требованию, TTL
  автовыгрузки, передача на GPU 0–100%, Flash Attention, KV-кэш на GPU,
  eval batch size, physical batch size и число параллельных предсказаний.
- Пресеты запуска: сохранить набор параметров, применить к чату и назначить
  по умолчанию для новых чатов.
- Параметры на чат: `temperature`, `top_p`, `top_k`, `repeat_penalty`,
  `max_tokens`, system prompt и формат ответа.
- Форматы ответа: обычный текст, JSON-объект, JSON по схеме и GBNF.
- Библиотека промптов: встроенные шаблоны и свои.
- Остаток контекста над полем ввода с предупреждением при остатке <20% и <10%.
- Статистика ответа: время до первого токена, скорость `tok/s` по времени
  после первого токена, общее время и токены запроса/ответа.
- Необязательный мостик к `lms`: загрузка, перезагрузка и выгрузка модели,
  оценка памяти и принудительный оффлоад на GPU.
- MCP-инструменты LM Studio через нативный API.
- Диагностика: последние запросы, ошибки, состояние сервера и копирование лога.

### Серверы и подключения

- Четыре протокола: нативный LM Studio, OpenAI Chat Completions,
  OpenAI Responses и Anthropic Messages.
- Пресеты OpenAI, Anthropic, OpenRouter, Groq и Ollama; адрес, ключ и ID
  модели можно ввести вручную.
- Несколько серверов одновременно и активный сервер для каждого чата.
- Три режима подключения: локальная сеть, только relay и смешанный
  (LAN, иначе relay). В смешанном приложение само проверяет сеть и показывает
  активный транспорт.
- Аккаунты relay: администратор создаёт пользователей в веб-панели, а
  пользователь вводит адрес, логин и пароль. Устройства и локальные адреса
  подставляются автоматически.
- Серверы в настройках сгруппированы по relay-аккаунту; ручные профили и
  внешние API собраны в группе «Без аккаунта relay».
- Подключение и отключение сервера из меню: «Подключиться» проверяет связь и
  делает сервер активным, «Отключиться» переводит приложение в офлайн.
- Проверка подключения и понятные сообщения об ошибках.
- Для внешних API недоступны relay, мостик, MCP и управление загрузкой
  моделей: запросы идут напрямую по HTTPS.

### Синхронизация и передача

- Синхронизация чатов и серверов между устройствами в одной локальной сети:
  поиск по LAN, сопряжение по 8 цифрам, E2E-обмен и автосинхронизация при
  старте.
- Синхронизация через relay из любой сети: ключ восстановления, список
  устройств, tombstones и дедупликация вложений.
- Передача сервера одним кодом или QR: целиком или по одному, с relay и без,
  с предупреждением перед показом токена relay.
- Перенос профиля: серверы, параметры генерации, оформление и свои промпты.
  API-токены и токены мостика в профиль не попадают.

### Интерфейс

- Material 3, светлая, тёмная и системная тема.
- Встроенные шрифты Inter и Manrope, JetBrains Mono для кода, размер текста
  90–120%, обычная и компактная плотность, импорт собственного TTF.
- Адаптивный интерфейс: постоянный сайдбар на Windows и drawer на телефоне;
  сайдбар сворачивается кнопкой или `Ctrl+B`, ширина запоминается.
- Заголовок окна Windows следует теме приложения.
- Горячие клавиши: `Ctrl+N` — новый чат, `Ctrl+F` — поиск, `Ctrl+B` — сайдбар,
  `Ctrl+,` — настройки, `Esc` — остановить ответ.
- Русский и английский интерфейс, системный язык или выбор вручную.
- Индикатор «нет связи» и кнопка повторного подключения.

### Данные и безопасность

- История чатов хранится на устройстве в JSON с резервной копией.
- API-токены и токены мостика лежат в системном хранилище (Android Keystore /
  Windows Credential Manager), а не в JSON.
- Токены не попадают в экспорт, профиль, синхронизацию и передачу сервера.
- E2E-шифрование синхронизации по LAN и через relay: X25519 + AES-256-GCM.
- Автообновление через GitHub Releases с проверкой SHA-256.
- APK проверяется по сертификату установленного приложения. Windows-сборки
  ставятся вручную.

## Быстрый старт

Скачайте [последний релиз](https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases/latest).

### Android

- `lm-chat-universal.apk` — для любого устройства.
- `lm-chat-arm64-v8a.apk`, `lm-chat-armeabi-v7a.apk`, `lm-chat-x86_64.apk` —
  компактные сборки под конкретную архитектуру.
- Universal и split APK подписаны одним ключом и имеют одинаковый
  `versionCode`, поэтому ставятся поверх предыдущих версий.
- Переход со старого идентификатора приложения и перенос данных описаны в
  [Installation](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Installation).

### Windows

Windows-сборки больше не публикуются в релизах. Соберите приложение и
установщик локально по инструкции в [Building](wiki/Building.md); готовый
установщик запускается вручную.

### LM Studio

1. Откройте **Developer → Start Server**. Порт по умолчанию — `1234`.
2. Включите **Serve on Local Network**.
3. При необходимости включите **Require Authentication** и создайте токен.
4. В Lumen Bridge: **Настройки → Серверы → +** и укажите адрес без `/v1`:

   ```
   http://192.168.1.50:1234
   ```

5. Телефон и компьютер должны быть в одной сети. Если включён файрвол,
   разрешите порт `1234/tcp`.

HTTP разрешён только для локальных адресов (`192.168/16`, `10/8`,
`172.16/12`, `100.64/10` для Tailscale, `localhost`, `.local`). Для внешнего
адреса нужен HTTPS.

Подробная настройка, headless Ubuntu и параметры запуска — в
[LM Studio](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/LM-Studio).

### Внешние API

1. Добавьте сервер и выберите протокол: OpenAI Chat Completions,
   OpenAI Responses или Anthropic Messages.
2. Выберите пресет OpenAI, Anthropic, OpenRouter, Groq или Ollama, либо
   введите адрес, ключ и ID модели вручную.
3. Если провайдер не отдаёт `/v1/models`, модель можно ввести вручную.

Что поддерживается:

- **Chat Completions** — потоковый текст, reasoning, usage и повтор запроса без
  неподдерживаемых параметров.
- **Responses** — `instructions`, `input`, изображения, `store: false`,
  JSON-схема и события `response.*`.
- **Anthropic Messages** — отдельный system prompt, чередование ролей,
  base64-изображения, `max_tokens`, `thinking` и usage.

Если ответ обрезан по лимиту токенов или провайдер не принял часть параметров,
приложение показывает пояснение под ответом.

Ключи хранятся только на устройстве. Внешние API работают напрямую по HTTPS:
relay, мостик GPU, MCP и управление загрузкой моделей к ним не применяются.

### Relay

1. Администратор создаёт пользователя в веб-панели relay.
2. В приложении: **Настройки → Аккаунт relay**.
3. На компьютере с LM Studio установите агент:

   ```bash
   lm-relay-agent enroll --relay https://relay.example.com --code K7M4-P9QX
   ```

   На Windows привязку и автозапуск ставит
   `install-agent.ps1 -Relay https://… -Code …`; можно привязать и по логину.

4. Серверы появятся автоматически в смешанном режиме и будут сгруппированы по
   аккаунту.

Подробнее: [Аккаунты relay](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Accounts)
и [Удалённый доступ](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Remote).

## Документация

| Раздел | Что внутри |
|---|---|
| [Установка](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Installation) | Android, Windows, первый запуск, перенос данных |
| [Обновление](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Updating) | Автообновление и ручная установка |
| [colibri](wiki/Colibri) | Подключение, локальный запуск, телеметрия |
| [LM Studio](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/LM-Studio) | Сервер, сеть, контекст, GPU, headless Ubuntu |
| [Мостик к `lms`](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Bridge) | Загрузка моделей, оценка памяти, фоновые задания |
| [MCP-инструменты](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/MCP) | Подключение инструментов LM Studio |
| [Аккаунты relay](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Accounts) | Пользователи, привязка агента, группы серверов |
| [Удалённый доступ](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Remote) | Relay, агент, E2E и отпечатки ключей |
| [Синхронизация](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Sync) | LAN, relay, ключ восстановления, устройства |
| [Передача сервера](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Share) | Код, QR и предупреждения о токенах |
| [Ветки диалога](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Branches) | Ветвление и возврат к исходному чату |
| [Частые вопросы](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/FAQ) | Короткие ответы на типовые вопросы |
| [Устранение неполадок](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Troubleshooting) | Ошибки 401/403/404/503, сеть, relay |
| [Безопасность](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Security) | Модель угроз, токены, E2E, обновления |
| [Сборка и релиз](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Building) | Локальная сборка, CI и автоматический релиз |

Исходники страниц лежат в [`wiki/`](wiki). После правок их нужно перенести в
вики-репозиторий:

```bash
git clone https://github.com/Lumen-Bridge/Lumen-Bridge-CB.wiki.git /tmp/lm-chat-wiki
cp wiki/*.md /tmp/lm-chat-wiki/
git -C /tmp/lm-chat-wiki add -A
git -C /tmp/lm-chat-wiki commit -m "Update wiki"
git -C /tmp/lm-chat-wiki push
```

## Релизы

Релизы приложения публикуются в
[Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases).
Тег создаётся в этом репозитории, а сборку запускает App-workflow:

```bash
python3 tools/release_version.py bump --base 2.5.0 --type F --area C --number 4
# отредактируйте release-notes/v2.5.0-FC4.md
git add -A && git commit -m "Release v2.5.0-FC4"
git tag v2.5.0-FC4 && git push origin main --tags
tools/release.sh v2.5.0-FC4
```

CI собирает подписанный APK, официальный `lm-chat-universal.apk`, Windows
`setup.exe` и portable zip, Linux-архив, `SHA256SUMS` и `update.json`.
Relay-бинарники публикуются отдельно в
[Lumen-Bridge-Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay/releases).

## Сборка

Требования:

- Flutter 3.47+ (CI использует 3.47.2) и Dart из Flutter;
- JDK 17+ и Android SDK (platform 36, build-tools 36) — для APK;
- Visual Studio с рабочей нагрузкой «Разработка классических приложений на
  C++» и Windows 10 SDK — для Windows;
- Inno Setup 6 — для установщика.

```bash
flutter pub get
flutter analyze
flutter test
```

### APK

```bash
flutter build apk --release
flutter build apk --release --split-per-abi
```

Готовые файлы: `build/app/outputs/flutter-apk/`. Для публикации нужен
`android/key.properties` и постоянный keystore; без него release-сборка
завершается ошибкой. Подробности — в
[Сборке](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Building).

В `android/settings.gradle.kts` и `android/build.gradle.kts` репозитории
`google()` заменены на зеркала Huawei Cloud и Tencent Nexus — это помогает
собирать APK в сети без доступа к `dl.google.com`. Если прямой доступ есть,
можно вернуть стандартный `google()`.

### Windows (вручную)

```powershell
.\tools\build_windows_installer.ps1
```

Скрипт собирает Windows release и компилирует установщик в
`dist/lumen-bridge-setup-<версия>.exe`. Portable-архив можно собрать вручную:

```powershell
Compress-Archive `
  -Path "build\windows\x64\runner\Release\*" `
  -DestinationPath "dist\lumen-bridge-windows-x64.zip" -CompressionLevel Optimal
```

Для автоматического обновления Windows установщик должен быть подписан
Authenticode; в CI Windows-сборка публикуется без подписи и ставится вручную.

### Автоматический релиз

Релиз собирает workflow **Release** в
[Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App):

1. проверяет, что тег, `version` в `pubspec.yaml` и `appVersionLabel`
   совпадают;
2. запускает форматирование, `flutter analyze`, Flutter-тесты и self-tests
   мостика;
3. собирает подписанный APK и официальный universal APK;
4. собирает Windows `setup.exe` и portable zip;
5. собирает Linux-архив;
6. считает `SHA256SUMS`, `SHA256SUMS-fork` и `update.json`, создаёт GitHub
   Release.

Тело релиза берётся из `release-notes/vX.Y.Z.md`. Android-секреты хранятся в
App-репозитории; без них сборка APK завершается ошибкой.

### Проверки

| Workflow | Что делает |
|---|---|
| `CI` | форматирование, analyze, тесты, сборка APK |
| `Security` | OSV-скан зависимостей, dependency review и SBOM |
| `CodeQL` | анализ Python-скриптов мостика |
| `Secret scan` | gitleaks |

Сборка релизов и relay-тесты живут в отдельных репозиториях:
[Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App) и
[Lumen-Bridge-Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay).

## Структура

```text
lib/
  main.dart                    точка входа, тема, роутинг
  app_state.dart               состояние и координация подсистем
  api.dart                     HTTP, SSE, мостик и провайдерные протоколы
  api_exception.dart           ошибки API
  chat_chunks.dart             потоковые чанки и usage
  models.dart                  серверы, чаты, сообщения, настройки запуска
  generation_controller.dart   клиенты, стриминг и отмена по чатам
  history_store.dart           JSON-история, backup, isolate
  updater.dart                 проверка и установка обновлений
  providers/
    openai_protocol.dart       OpenAI Chat Completions и Responses
    anthropic_protocol.dart    Anthropic Messages
    provider_common.dart       общие разборы ответов
  sync/
    discovery.dart             поиск устройств по LAN
    server.dart                HTTP-сервер синхронизации
    relay_sync.dart            синхронизация через relay
    merge.dart                 слияние чатов и серверов
    crypto.dart                E2E-ключи и шифрование
  screens/
    welcome_screen.dart        первичная настройка
    home_screen.dart           чат, drawer и сайдбар
    settings_screen.dart       серверы, аккаунты и параметры
    sync_screen.dart           LAN и relay-синхронизация
    diagnostics_screen.dart    лог и состояние сервера
  widgets/
    message_bubble.dart        сообщения, варианты и статистика
    provider_editor.dart       редактор внешнего провайдера
    server_edit_dialog.dart    настройка сервера и мостика
    ...
colibri-control/               панель управления сервером colibri
tools/
  lms_gpu_bridge.py            HTTP-мостик к `lms load`
  test_lms_gpu_bridge.py       самопроверка мостика
  build_windows_installer.ps1  Windows-сборка и Inno Setup
release-notes/                 тела будущих GitHub Releases
.github/workflows/             CI и проверки безопасности
android/ windows/ installer/   платформенные проекты и установщик
wiki/                          исходники вики
```

## Безопасность

- Приложение не отправляет чаты в облако. Локальный режим работает напрямую с
  LM Studio по вашей сети.
- API-токены и токены мостика хранятся в системном хранилище и не попадают в
  JSON-историю, экспорт, профиль и синхронизацию.
- Синхронизация по LAN и через relay шифруется X25519 + AES-256-GCM; relay
  хранит только зашифрованные данные и метаданные.
- APK обновляется только с тем же сертификатом, что и установленное
  приложение.
- SHA-256 ассетов публикуется в `SHA256SUMS`, а приложение дополнительно
  проверяет digest из GitHub API.
- HTTP разрешён только для локальных адресов; публичный HTTP отклоняется.

Подробная модель угроз — в
[Безопасности](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/wiki/Security).

## Ограничения

- Локальный режим работает только в локальной сети. Для доступа снаружи
  используйте relay или Tailscale, не открывая порт LM Studio в интернет.
- Внешние OpenAI/Anthropic-совместимые API работают напрямую по HTTPS: relay,
  мостик GPU, MCP и параметры загрузки моделей к ним не применяются.
- Tool calling для внешних API пока не поддерживается; инструменты LM Studio
  работают через нативный MCP-путь.
- Синхронизация по LAN требует, чтобы оба приложения были открыты; Android
  слушает только на переднем плане.
- Голосовой ввод использует системный сервис распознавания Android (обычно
  Google). Если на устройстве нет офлайн-пакета, аудио может отправляться в
  сеть Google; чаты и тексты в LM Studio при этом не пересылаются.
- GBNF-грамматика поддерживается llama.cpp-совместимыми серверами. LM Studio
  может проигнорировать поле `grammar` — для неё используйте JSON Schema.
- Windows-автообновление работает только с подписанным Authenticode
  установщиком; неподписанный EXE ставится вручную.
- Linux-архив и Windows-установщик собираются и публикуются в
  Lumen-Bridge-App.

## Участие

Issues и pull requests приветствуются. Перед отправкой изменений:

```bash
dart format lib test
flutter analyze
flutter test
```

Relay-изменения проверяются в
[Lumen-Bridge-Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay).

Не коммитьте `android/key.properties`, keystore, сертификаты, токены и
`lm_chat_data.json`. CI должен быть зелёным.

## Лицензия

Проект распространяется по лицензии [MIT](LICENSE). Встроенные шрифты Inter,
Manrope и JetBrains Mono — под SIL Open Font License 1.1; тексты лицензий
лежат в `assets/fonts/OFL-*.txt`.
