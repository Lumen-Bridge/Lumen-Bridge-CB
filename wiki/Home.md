# LM Chat

Клиент для **LM Studio** и внешних **OpenAI/Anthropic-совместимых API** на
Android и Windows. Модель LM Studio работает на вашем компьютере, а приложение
общается с ней по локальной сети или через relay. Внешние провайдеры
подключаются напрямую по HTTPS с вашим API-ключом.

- Репозиторий: <https://github.com/creator-mine/lm-chat>
- Плагин доступа модели к компьютеру: <https://github.com/creator-mine/lm-computer>
- Полный список возможностей: [README](https://github.com/creator-mine/lm-chat#readme)

## Быстрый старт

| Шаг | Что сделать |
|---|---|
| 1 | В LM Studio: **Developer → Start Server**, включить **Serve on Local Network** |
| 2 | Установить приложение: APK на Android или установщик на Windows — см. [Installation](https://github.com/creator-mine/lm-chat/wiki/Installation) |
| 3 | Ввести адрес сервера, например `http://192.168.1.50:1234` — без `/v1` |
| 4 | Если в LM Studio включена авторизация, вставить API-токен |
| 5 | Нажать «Проверить подключение», выбрать модель и писать |

Для LM Studio телефон и компьютер должны быть в одной сети. HTTP разрешён
только для локальных адресов; для внешнего endpoint нужен HTTPS или Tailscale
(см. [Security](https://github.com/creator-mine/lm-chat/wiki/Security)).

Для OpenAI или Anthropic в «Серверах и настройках» выберите пресет или
протокол, укажите адрес API и ключ. ID модели можно ввести вручную, если
провайдер не отдаёт `/v1/models`.

## Страницы

| Страница | О чём |
|---|---|
| [Installation](https://github.com/creator-mine/lm-chat/wiki/Installation) | Установка на Android и Windows, первый запуск, где лежат данные |
| [Updating](https://github.com/creator-mine/lm-chat/wiki/Updating) | Как обновить приложение и почему обновление иногда не ставится |
| [LM-Studio](https://github.com/creator-mine/lm-chat/wiki/LM-Studio) | Настройка сервера LM Studio, контекст, GPU, headless |
| [Bridge](https://github.com/creator-mine/lm-chat/wiki/Bridge) | Мостик к `lms`: принудительный оффлоад, генерация в фоне |
| [Аккаунты relay](https://github.com/creator-mine/lm-chat/wiki/Accounts) | Вход, привязка сервера, автозапуск агента, группы серверов |
| [FAQ](https://github.com/creator-mine/lm-chat/wiki/FAQ) | Короткие ответы: «как обновить плагин», «почему не на 100% GPU» и т. п. |
| [Troubleshooting](https://github.com/creator-mine/lm-chat/wiki/Troubleshooting) | Что проверить, если нет связи, обрывается ответ, не ставится обновление |
| [Security](https://github.com/creator-mine/lm-chat/wiki/Security) | Модель безопасности, токены, cleartext HTTP, проверка обновлений |
| [Building](https://github.com/creator-mine/lm-chat/wiki/Building) | Сборка APK и EXE, подпись, чек-лист релиза |

## Версии и совместимость

- Приложение: Flutter 3.47+, Android 7.0+ (API 24), Windows 10/11 x64.
- LM Studio 0.4+ — нативные методы `/api/v1/*`; на более старых версиях
  приложение откатывается к `/v1/models` и JIT-загрузке.
- Внешние API: OpenAI Chat Completions, OpenAI Responses и Anthropic Messages.
  Контекст, TTL, GPU и MCP к ним не применяются.
- Плагин `lm-computer` необязателен: без него чат работает, но модель не
  получает доступ к компьютеру.

Страницы этой вики хранятся в репозитории в каталоге
[`wiki/`](https://github.com/creator-mine/lm-chat/tree/main/wiki) — правки удобнее
делать там, а затем публиковать в вики.
