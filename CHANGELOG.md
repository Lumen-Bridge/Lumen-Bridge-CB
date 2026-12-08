# Changelog

All notable changes to Lumen Bridge are documented here. The project follows
the fork's release scheme:

```
v2.5.0-FC1
│      ││└─ update number
│      │└── area: C = Colibri, R = Relay, L = LM Computer/MCP, B = Bridge
│      └─── type: T = Technical, S = Security, H = Hotfix, P = Pre-release,
│              F = Feature
└────────── base version
```

A newer base always wins. Inside one base the new type/area tags sort after
the legacy `r`/`c`/`W` tags, so `2.5.0-FC1` is offered over `0.1.1-c3`.

## v2.5.0-FB1 — 2026-12-08

### Added

- Independent chat scrolling: while the user reads above the bottom, streaming
  tokens no longer move the viewport. The 24 px bottom zone follows the stream;
  the "down" button shows a dot when new tokens arrived.
- Per-chat reading position: switching away during an answer and back restores
  the same place. Chats left at the bottom reopen at the bottom.

### Fixed

- Bridge errors no longer dump the whole `lms load` spinner history into the
  chat: ANSI frames, `Loading … 69%` lines and bare `[?25l` tails are removed.
- An engine crash is explained in one line, and if the model ends up loaded the
  answer continues with a GPU notice instead of an error.

### Changed

- Returning to the app no longer jumps to the newest message when the user was
  reading above.

## v2.5.0-FC4 — 2026-12-08

### Changed

- Moved to the `Lumen-Bridge` organization: application and panel in
  `Lumen-Bridge-CB`, installers in `Lumen-Bridge-App`, relay in
  `Lumen-Bridge-Relay`.
- Renamed the application to **Lumen Bridge**. The Android package stays
  `app.lmchat`, so existing installs upgrade in place.
- App releases are built by CI in `Lumen-Bridge-App`; Windows installers and
  portable archives are published again.

### Added

- Colibri Control "Server" view: CPU, RAM, swap, disk and NVIDIA GPU metrics,
  systemd service status and restart, engine details, config backup/restore,
  log download and the relay agent log.

### Fixed

- Linux without a Secret Service no longer shows
  `PlatformException(Libsecret …)`: tokens fall back to a private `0600`
  file instead of being lost.
- The updater now reads `Lumen-Bridge/Lumen-Bridge-App` releases and accepts
  both `lumen-bridge-*` and legacy `lm-chat-*` asset names.

## v2.5.0-FC3 — 2026-12-08

### Added

- `colibri-control/` in the repository: local panel for models, relay, logs,
  image settings and reasoning mode, with `install.sh`.
- Image settings: maximum photo side in px (`0` = original) and optional
  answer-token cap (`0` = no cap).
- Reasoning mode for colibri: auto, on (`--think`) or off (`--no-think`).

### Fixed

- Attached images no longer flicker while reasoning text streams: decoded
  bytes are cached per attachment instead of being rebuilt on every frame.

### Changed

- Releases no longer include Windows installers or portable archives. Windows
  builds remain available through the manual script and workflow.

## Unreleased

### Added

- The colibri proxy advertises `vision` / `input_modalities: [text, image]`
  for models that link an `mmproj` in `gguf.json`, so the app enables image
  attachments for LFM3-VL and other multimodal colibri models.
- The colibri proxy shrinks attached photos before forwarding them (LFM3
  vision prefill on CPU drops from ~2 minutes to ~20 seconds at 512 px).
- Colibri Control exposes the image limit and an optional answer-token cap:
  `0` px keeps the original resolution, `0` tokens means no cap.

## v2.5.0-FC2 — 2026-12-08

### Changed

- The updater now checks `creator-mine/lm-chat` instead of the old fork
  repository.
- Documentation, wiki and release scripts point at the team repository.

### Note

- Existing installations must install 2.5.0-FC2 manually once, because the
  previously released APK still looks for the old repository.

## v2.5.0-FC1 — 2026-12-08

### Changed

- Rebased the fork on upstream LM Chat 2.5.0: external OpenAI/Anthropic
  providers, relay accounts, server groups and sync.
- Unified `ServerBackend` with upstream `ServerProtocol`; old fork profiles
  are migrated from the `backend` JSON key automatically.
- The server editor combines the upstream provider selector with the colibri
  launcher fields.
- Release workflow builds the signed fork APK, downloads the official
  universal APK unchanged, and publishes checksums plus `update.json`.

### Fixed

- `tok/s` excludes the time to the first token in both the live counter and
  the saved message.
- Relay outages keep resumable colibri and bridge jobs alive for up to ten
  minutes.
- Android updates only select `lm-chat-fork-*.apk`.
- UTF-8 responses from the relay proxy decode correctly.

## v0.1.1-FC1 — 2026-12-07

### Added

- New release scheme `vX.Y.Z-<type><area><number>`:
  `T` technical, `S` security, `H` hotfix, `P` pre-release, `F` feature;
  `C` Colibri, `R` relay, `L` LM Computer/MCP, `B` bridge.
- Update chooser: filter by update type, pick any version, and roll back.
  Android downgrade is still limited by the platform and is explained in the
  UI.

### Fixed

- Android updater selects `lm-chat-fork-*.apk`, not the official
  `lm-chat-universal.apk`.
- Live and final `tok/s` exclude the time to the first token.
- The update list handles every release, not only `/releases/latest`.

## v0.1.1-c3 — 2026-12-07

### Fixed

- Message `tok/s` now uses decoding time instead of the whole request time.
  The first-token latency (and a bridge job's model load/prompt wait) no
  longer lowers the displayed speed. The message caption shows decoding time;
  the stats sheet still shows total time and first-token time separately.
- New regression test for a message with `firstTokenMs`.

## v0.1.1-c2 — 2026-12-07

### Fixed

- A relay outage no longer loses a colibri answer. The app retries
  `502/503/504` and transport errors while polling a bridge job for up to ten
  minutes and resumes from the last received `jobSeq`; the job stays on the
  proxy, so there is no duplicate generation.
- `lm-relay-agent` 0.4.2 bounds the WebSocket handshake (20 s) and TLS
  handshake (10 s). A dead route no longer keeps the agent stuck in a dial for
  minutes; it retries promptly.
- Cyrillic over E2E: response headers are normalized, bodies are decoded as
  UTF-8 and the proxy escapes non-ASCII JSON.

### Tests

- 390 Flutter tests pass; `flutter analyze` is clean.
- New regression test: two `503` relay answers followed by a successful job
  response.

## v0.1.1-c1 — 2026-12-07

### Added

- Resumable colibri chat jobs in the proxy: `POST /chat`,
  `GET /chat/<job>?since=<n>`, `POST /chat/<job>/cancel`. The generation keeps
  running when the app is closed or the network drops.
- The fork app uses these jobs for colibri, persists `jobId`/`jobSeq`, and
  re-attaches on startup, app resume or with «Догрузить ответ».
- `resolvedBackend` is persisted, so an auto-detected colibri server still has
  its bridge URL after a restart.

### Limitations

- The official APK has no resume protocol; this works in the fork app.
- Jobs live in the proxy memory and expire after one hour (or when the proxy
  restarts).

## v0.1.1-r2 — 2026-12-07

### Fixed

- SSE answers are forwarded as soon as colibri produces a token: the proxy
  uses `read1` instead of waiting for an 8 KiB block, sends chunked SSE with
  `Cache-Control: no-cache` and `X-Accel-Buffering: no`, and emits a
  `: keep-alive` comment every 15 seconds during silent tool calls.
- Bad connections: the stream idle timeout is now 3 minutes, a transport
  error before the first token is retried once (with a 2-second pause, and a
  LAN/relay switch in mixed mode), and a partial answer is kept for
  «Продолжить ответ» instead of being discarded.

## v0.1.1-r1 — 2026-12-07

First public fork release. Based on LM Chat 2.1.2.

### Added

- **colibri backend**: server type, automatic detection, `/health` telemetry,
  expert/profile/power panels and model metadata.
- **Local colibri launch** on Linux, Windows and macOS through `coli serve`.
- **Multi-model LM Studio-compatible proxy** (`tools/colibri_lmstudio_proxy.py`):
  lists every model from `~/colibri-models` and loads the selected one on
  demand. The stock/official LM Chat APK works through
  `http://LAN_IP:8000` without rebuilding.
- **Stock APK launcher**: `start-official.sh` starts the proxy and the
  `lm-colibri-proxy.service` systemd user service; `start-official-prompt.sh`
  asks at login whether to start it (niri `spawn-at-startup` and XDG autostart).
- **Relay improvements**: pinned relay hostname for flaky DNS, device sharing,
  per-user access and a stable tunnel.
- **Update architecture**: `vX.Y.Z-channelN` tags, channel-aware updater,
  SHA-256 verification and GitHub Actions release pipeline.
- **Official Android APK**: releases attach the unmodified
  `lm-chat-universal.apk` from `creator-mine/lm-chat`; the fork does not
  rebuild or re-sign it.
- Linux portable archive in releases.

### Fixed

- `503` from the stock APK when the relay device was offline because the agent
  could not resolve the relay hostname.
- `503` when colibri's engine was shutting down: the proxy now restarts the
  model and retries the request once.
- Unknown endpoints no longer return `503`; telemetry returns `200 {}` and
  everything else returns `404`, so the app falls back cleanly.
- The proxy is a real systemd service (`Restart=always`); the periodic
  watchdog and PC reboot logic were removed. Recovery is event-driven.
- Stale process/pid handling, log rotation and safer port checks in
  `start-official.sh`.

### Changed

- Fork versioning starts at `0.1.1-r1` (desktop build `5001`). Android uses
  the official upstream APK, attached to the release unchanged.
- The updater points at `creator-mine/lm-chat` and can be overridden with
  `--dart-define=LM_CHAT_REPO=owner/repo`.
- Linux update checks select `lm-chat-*-linux-x64.tar.gz` and offer the
  release page instead of the Android/Windows installer flow.
