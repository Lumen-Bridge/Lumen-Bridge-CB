#!/usr/bin/env bash
#
# Makes the stock/official lm-chat APK work with colibri, without rebuilding it.
#
# Starts a multi-model LM Studio-compatible proxy on 0.0.0.0:8000. The proxy
# lists every model in ~/colibri-models, and starts the selected model's
# `coli serve` on demand (on 127.0.0.1:8011). The official APK keeps using
# http://LAN_IP:8000 and the normal LM Chat model picker.
#
# Usage:
#   ./start-official.sh [options]
#
# Options:
#   --model PATH        optional model to load immediately
#   --models-dir DIR    where models live (default: ~/colibri-models)
#   --coli PATH         colibri executable (default: auto-detect)
#   --proxy-port PORT   port for the APK (default: 8000)
#   --backend-port PORT private colibri port (default: 8011)
#   --ctx TOKENS        default context (default: 65536)
#   --token TOKEN       require this token from the APK (default: none)
#   -h, --help          show this help

set -u
set -o pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROXY_HOST="0.0.0.0"
PROXY_PORT="${COLI_PROXY_PORT:-8000}"
BACKEND_HOST="127.0.0.1"
BACKEND_PORT="${COLI_BACKEND_PORT:-8011}"
CTX="${COLI_CTX:-65536}"
TOKEN="${COLI_PROXY_TOKEN:-}"
MODEL="${COLI_MODEL:-}"
MODELS_DIR="${COLIBRI_MODELS_DIR:-$HOME/colibri-models}"
COLI_BIN="${COLI_BIN:-}"

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/lm-chat"
PROXY_LOG="$STATE_DIR/official-proxy.log"
PROXY_PID_FILE="$STATE_DIR/official-proxy.pid"

info()  { printf '\033[1;36m%s\033[0m\n' "$*"; }
warn()  { printf '\033[1;33m%s\033[0m\n' "$*" >&2; }
fail()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }

usage() {
  awk 'NR > 2 && /^#/ { sub(/^# ?/, ""); print; next } NR > 2 { exit }' "$0"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --model)        MODEL="${2:-}"; shift 2 ;;
    --models-dir)   MODELS_DIR="${2:-}"; shift 2 ;;
    --coli)         COLI_BIN="${2:-}"; shift 2 ;;
    --proxy-port)   PROXY_PORT="${2:-}"; shift 2 ;;
    --backend-port) BACKEND_PORT="${2:-}"; shift 2 ;;
    --colibri-port) BACKEND_PORT="${2:-}"; shift 2 ;;
    --ctx)          CTX="${2:-}"; shift 2 ;;
    --token)        TOKEN="${2:-}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              fail "Неизвестный параметр: $1"; usage; exit 2 ;;
  esac
done

find_coli() {
  if [ -n "$COLI_BIN" ]; then
    [ -x "$COLI_BIN" ] && { printf '%s\n' "$COLI_BIN"; return 0; }
    return 1
  fi
  local candidate
  if command -v coli >/dev/null 2>&1; then
    command -v coli
    return 0
  fi
  for candidate in \
    "$ROOT/c/coli" \
    "$ROOT/../colibri/c/coli" \
    "$HOME/colibri/c/coli" \
    "$HOME/colibri/coli" \
    "/opt/colibri/c/coli" \
    "/usr/local/bin/coli" \
    "/usr/bin/coli"; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  candidate="$(find "$HOME" -maxdepth 5 -type f -name coli -perm -u+x \
      -not -path '*/.cache/*' -not -path '*/node_modules/*' \
      -not -path '*/.git/*' 2>/dev/null | head -n 1)"
  [ -n "$candidate" ] && printf '%s\n' "$candidate"
}

port_busy() {
  ss -ltn 2>/dev/null |
    awk -v port=":$1" '$4 ~ (port "$") { found = 1 } END { exit !found }'
}

if ! COLI_BIN="$(find_coli)"; then
  fail "colibri не найден. Укажите --coli PATH."
  exit 1
fi
info "colibri: $COLI_BIN"
info "Модели: $MODELS_DIR"

mkdir -p "$STATE_DIR"

# Keep the previous log across restarts; trim it if it grows too large.
if [ -f "$PROXY_LOG" ] && [ "$(wc -c <"$PROXY_LOG" 2>/dev/null || echo 0)" -gt 5242880 ]; then
  tail -c 1048576 "$PROXY_LOG" >"$PROXY_LOG.tmp" && mv "$PROXY_LOG.tmp" "$PROXY_LOG"
fi

# Clean up a proxy left behind by the old nohup layout.
if [ -f "$PROXY_PID_FILE" ]; then
  old="$(cat "$PROXY_PID_FILE" 2>/dev/null || true)"
  if [ -n "$old" ] &&
     tr '\0' ' ' <"/proc/$old/cmdline" 2>/dev/null |
       grep -q 'colibri_lmstudio_proxy.py'; then
    kill "$old" 2>/dev/null || true
    sleep 1
    kill -9 "$old" 2>/dev/null || true
  fi
  rm -f "$PROXY_PID_FILE"
fi
# Stop the old direct-colibri / simple-proxy layout.
"$COLI_BIN" stop --port 8001 >/dev/null 2>&1 || true

if port_busy "$PROXY_PORT"; then
  fail "Порт $PROXY_PORT занят. Остановите старый прокси или задайте --proxy-port."
  exit 1
fi
if port_busy "$BACKEND_PORT"; then
  warn "Порт $BACKEND_PORT занят; останавливаю старый colibri."
  "$COLI_BIN" stop --port "$BACKEND_PORT" >/dev/null 2>&1 || true
  sleep 2
  if port_busy "$BACKEND_PORT"; then
    fail "Порт $BACKEND_PORT всё ещё занят. Задайте --backend-port."
    exit 1
  fi
fi

proxy_args=(
  --listen-host "$PROXY_HOST"
  --listen-port "$PROXY_PORT"
  --backend-host "$BACKEND_HOST"
  --backend-port "$BACKEND_PORT"
  --coli "$COLI_BIN"
  --models-dir "$MODELS_DIR"
  --ctx "$CTX"
  --log "$STATE_DIR/official-colibri.log"
)
if [ -n "$MODEL" ]; then
  proxy_args+=(--default-model "$MODEL")
fi
if [ -n "$TOKEN" ]; then
  proxy_args+=(--token "$TOKEN")
fi

info "Запускаю прокси на $PROXY_HOST:$PROXY_PORT (backend $BACKEND_HOST:$BACKEND_PORT)…"
info "Официальный APK:"
for ip in $(ip -4 -o addr show scope global 2>/dev/null |
    awk '{print $4}' | cut -d/ -f1); do
  printf '  телефон:   http://%s:%s\n' "$ip" "$PROXY_PORT"
done
printf '  этот ПК:   http://127.0.0.1:%s\n' "$PROXY_PORT"
if [ -n "$TOKEN" ]; then
  printf '  API-токен: %s\n' "$TOKEN"
else
  printf '  API-токен: не требуется (можно задать --token)\n'
fi
if [ -n "$MODEL" ]; then
  printf '  модель:    %s\n' "$MODEL"
else
  printf '  модель:    выберите в APK (список всех моделей)\n'
fi
printf '  логи:      %s | %s\n' "$PROXY_LOG" "$STATE_DIR/official-colibri.log"

# Optional image settings from Colibri Control. The panel writes them to
# ~/.config/colibri-control/config.json; 0 means "no limit".
CONTROL_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/colibri-control/config.json"
if [ -f "$CONTROL_CONFIG" ]; then
  image_max="$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1])).get("image_max_dimension", 512)))' "$CONTROL_CONFIG" 2>/dev/null || true)"
  vision_tokens="$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1])).get("vision_max_tokens", 0)))' "$CONTROL_CONFIG" 2>/dev/null || true)"
  [ -n "$image_max" ] && export COLIBRI_PROXY_IMAGE_MAX="$image_max"
  [ -n "$vision_tokens" ] && export COLIBRI_PROXY_VISION_MAX_TOKENS="$vision_tokens"
  thinking="$(python3 -c 'import json,sys; print(str(json.load(open(sys.argv[1])).get("thinking", "auto")))' "$CONTROL_CONFIG" 2>/dev/null || true)"
  [ -n "$thinking" ] && export COLIBRI_PROXY_THINKING="$thinking"
fi

info "Прокси работает в foreground; Ctrl+C остановит его и colibri."
exec python3 "$ROOT/tools/colibri_lmstudio_proxy.py" "${proxy_args[@]}" \
  >>"$PROXY_LOG" 2>&1
