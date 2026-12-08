# Lumen Bridge CB

Colibri Control, документация и HTTP-мостик к `lms` для **Lumen Bridge**.

| Репозиторий | Что внутри |
|---|---|
| [Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App) | исходники приложения и релизы APK, EXE, Linux |
| **Lumen-Bridge-CB** | Colibri Control, вики и мостик к `lms` |
| [Lumen-Bridge-Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay) | relay, агент и deploy-скрипты |

## Что здесь есть

- `colibri-control/` — локальная панель для сервера colibri: модели, прокси,
  relay, настройки изображений и режима размышления.
- `tools/lms_gpu_bridge.py` — HTTP-мостик, который выполняет `lms load` /
  `lms unload`, считает оценку памяти и держит генерацию на сервере.
- `tools/colibri_lmstudio_proxy.py` — LM Studio-совместимый прокси к colibri
  для официального APK.
- `start-official.sh`, `start-official-prompt.sh` — запуск прокси и автозапуск.
- `wiki/` — установка, LM Studio, relay, мостик, синхронизация, безопасность.

## Colibri Control

```bash
cd colibri-control
./install.sh
```

Панель открывается на `http://127.0.0.1:8799/`. Подробности — в
[`colibri-control/README.md`](colibri-control/README.md) и
[вики](wiki/Colibri.md).

## Мостик к `lms`

```bash
BRIDGE_TOKEN='длинный-случайный-токен' \
  python3 tools/lms_gpu_bridge.py
```

Проверка: `curl http://127.0.0.1:1235/health`. Полная инструкция —
[вики: мостик](wiki/Bridge.md).

## Приложение

Исходники, сборка и релизы APK/EXE/Linux — в
[Lumen-Bridge-App](https://github.com/Lumen-Bridge/Lumen-Bridge-App).
Там же `tools/release_version.py`, `release-notes/` и workflow релиза.

## Документация

Все страницы лежат в [`wiki/`](wiki) и открываются прямо на GitHub:
[установка](wiki/Installation.md), [LM Studio](wiki/LM-Studio.md),
[аккаунты relay](wiki/Accounts.md), [безопасность](wiki/Security.md),
[сборка](wiki/Building.md).

## Лицензия

Проект распространяется по лицензии [MIT](LICENSE).
