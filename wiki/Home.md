# Lumen Bridge

**Lumen Bridge** — форк **LM Chat** с поддержкой **colibri**: клиент для LM Studio, colibri,
внешних OpenAI/Anthropic-совместимых API на Android, Windows и Linux. Модель
работает на вашем компьютере или у провайдера, а приложение общается с ней по
локальной сети или HTTPS — без облака и без аккаунтов.

Версии: `v2.5.0-FC1` = база `2.5.0`, вид `F` (функция), часть `C`
(Colibri), номер `1`. Виды: `T` техническое, `S` безопасность, `H` hotfix,
`P` pre-release, `F` функция. Части: `C` Colibri, `R` relay,
`L` LM Computer/MCP, `B` Bridge. Подробнее — в
[Updating](Updating.md).

- Исходники приложения: <https://github.com/Lumen-Bridge/Lumen-Bridge-App>
- Colibri Control и вики: <https://github.com/Lumen-Bridge/Lumen-Bridge-CB>
- Релизы: <https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases>
- Relay: <https://github.com/Lumen-Bridge/Lumen-Bridge-Relay>
- Плагин доступа модели к компьютеру: <https://github.com/creator-mine/lm-computer>
- Полный список возможностей: [README](https://github.com/Lumen-Bridge/Lumen-Bridge-App#readme)

## Быстрый старт

| Шаг | Что сделать |
|---|---|
| 1 | LM Studio: **Developer → Start Server** и **Serve on Local Network**. colibri: `coli serve --host 0.0.0.0 --port 8000 --api-key ...` |
| 2 | Установить приложение: APK, Windows-установщик или Linux-архив — см. [Installation](Installation.md) |
| 3 | Ввести адрес сервера: `http://192.168.1.50:1234` для LM Studio или `http://192.168.1.50:8000` для colibri — без `/v1` |
| 4 | Если в LM Studio включена авторизация, вставить API-токен |
| 5 | Нажать «Проверить подключение», выбрать модель и писать |

Телефон и компьютер должны быть в одной сети. HTTP разрешён только для
локальных адресов; для внешнего endpoint нужен HTTPS или Tailscale
(см. [Security](Security.md)).

Для OpenAI или Anthropic в «Серверах и настройках» выберите пресет или
протокол, укажите адрес API и ключ. ID модели можно ввести вручную, если
провайдер не отдаёт `/v1/models`.

## Страницы

| Страница | О чём |
|---|---|
| [Installation](Installation.md) | Установка на Android и Windows, первый запуск, где лежат данные |
| [Updating](Updating.md) | Как обновить приложение и почему обновление иногда не ставится |
| [LM-Studio](LM-Studio.md) | Настройка сервера LM Studio, контекст, GPU, headless |
| [colibri](Colibri.md) | Подключение, локальный запуск, телеметрия, отличия от LM Studio |
| [Bridge](Bridge.md) | Мостик к `lms`: принудительный оффлоад, генерация в фоне |
| [Аккаунты relay](Accounts.md) | Вход, привязка сервера, автозапуск агента, группы серверов |
| [FAQ](FAQ.md) | Короткие ответы: «как обновить плагин», «почему не на 100% GPU» и т. п. |
| [Troubleshooting](Troubleshooting.md) | Что проверить, если нет связи, обрывается ответ, не ставится обновление |
| [Security](Security.md) | Модель безопасности, токены, cleartext HTTP, проверка обновлений |
| [Building](Building.md) | Сборка APK и EXE, подпись, чек-лист релиза |

## Версии и совместимость

- Приложение: Flutter 3.47+, Android 7.0+ (API 24), Windows 10/11 x64,
  Linux x64.
- LM Studio 0.4+ — нативные методы `/api/v1/*`; на более старых версиях
  приложение откатывается к `/v1/models` и JIT-загрузке.
- colibri — OpenAI-совместимый `/v1`; одна модель на процесс, контекст и GPU
  задаются при `coli serve`. На компьютере доступен локальный запуск из
  приложения.
- Внешние API: OpenAI Chat Completions, OpenAI Responses и Anthropic Messages.
  Контекст, TTL, GPU и MCP к ним не применяются.
- Плагин `lm-computer` необязателен: без него чат работает, но модель не
  получает доступ к компьютеру.

Страницы этой вики хранятся в репозитории в каталоге
[`wiki/`](https://github.com/Lumen-Bridge/Lumen-Bridge-CB/tree/main/wiki) — правки удобнее
делать там, а затем публиковать в вики.
