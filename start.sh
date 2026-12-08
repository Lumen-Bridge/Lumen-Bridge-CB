#!/usr/bin/env bash
#
# LM Chat launcher for Linux.
#
# Finds colibri and its models, asks whether to start `coli serve`, waits for
# the server, then opens the LM Chat desktop build. Press Ctrl+C or close the
# app to stop a service this script started (unless --keep-colibri is used).
#
# Usage:
#   ./start.sh [options]
#
# Options:
#   --coli PATH        colibri executable (default: auto-detect)
#   --model PATH       model to serve (default: ask / the only one found)
#   --models-dir DIR   where models live (default: ~/colibri-models)
#   --host HOST        bind address (default: 127.0.0.1)
#   --port PORT        port (default: 8000)
#   --api-key KEY      colibri API key; generated for a non-loopback host
#   --allowed-host H   extra Host header value (repeatable; LAN IPs are auto)
#   --app PATH         LM Chat binary (default: auto-detect the Linux build)
#   --yes              start colibri without asking
#   --no-colibri       do not start colibri, only open LM Chat
#   --keep-colibri     leave colibri running when LM Chat exits
#   -h, --help         show this help

set -u
set -o pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HOST="${COLI_HOST:-127.0.0.1}"
PORT="${COLI_PORT:-8000}"
API_KEY="${COLI_API_KEY:-}"
MODELS_DIR="${COLIBRI_MODELS_DIR:-$HOME/colibri-models}"
COLI_BIN="${COLI_BIN:-}"
APP_BIN="${LMCHAT_BIN:-}"
FLUTTER_BIN="${FLUTTER_BIN:-}"
ASSUME_YES=0
NO_COLIBRI=0
KEEP_COLIBRI=0
MODEL=""
ALLOWED_HOSTS="${COLI_ALLOWED_HOSTS:-}"
STARTED_PID=""
STARTED_BY_SCRIPT=0

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/lm-chat"
LOG_FILE="$STATE_DIR/colibri.log"
PID_FILE="$STATE_DIR/colibri.pid"
START_TIMEOUT="${COLI_START_TIMEOUT:-300}"

info()  { printf '\033[1;36m%s\033[0m\n' "$*"; }
warn()  { printf '\033[1;33m%s\033[0m\n' "$*" >&2; }
fail()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }

usage() {
  sed -n '3,24p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --coli)       COLI_BIN="${2:-}"; shift 2 ;;
    --model)      MODEL="${2:-}"; shift 2 ;;
    --models-dir) MODELS_DIR="${2:-}"; shift 2 ;;
    --host)       HOST="${2:-}"; shift 2 ;;
    --port)       PORT="${2:-}"; shift 2 ;;
    --api-key)    API_KEY="${2:-}"; shift 2 ;;
    --allowed-host) ALLOWED_HOSTS="${ALLOWED_HOSTS:+$ALLOWED_HOSTS }${2:-}"; shift 2 ;;
    --app)        APP_BIN="${2:-}"; shift 2 ;;
    --yes|-y)     ASSUME_YES=1; shift ;;
    --no-colibri) NO_COLIBRI=1; shift ;;
    --keep-colibri) KEEP_COLIBRI=1; shift ;;
    -h|--help)    usage; exit 0 ;;
    *)            fail "Неизвестный параметр: $1"; usage; exit 2 ;;
  esac
done

# colibri's CLI is a Python script in the repository or an installed wrapper.
find_coli() {
  if [ -n "$COLI_BIN" ]; then
    [ -x "$COLI_BIN" ] && { printf '%s\n' "$COLI_BIN"; return 0; }
    fail "Указанный colibri не исполняется: $COLI_BIN"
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
  # Last resort: a bounded search in the home directory.
  candidate="$(find "$HOME" -maxdepth 5 -type f -name coli -perm -u+x \
      -not -path '*/.cache/*' -not -path '*/node_modules/*' \
      -not -path '*/.git/*' 2>/dev/null | head -n 1)"
  if [ -n "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  return 1
}

# Model directories (config.json) and GGUF files, one per line.
find_models() {
  [ -d "$MODELS_DIR" ] || return 0
  {
    while IFS= read -r -d '' cfg; do
      dirname -- "$cfg"
    done < <(find "$MODELS_DIR" -maxdepth 5 -type f -name config.json \
        -not -path '*/.git/*' -print0 2>/dev/null)
    while IFS= read -r -d '' gguf; do
      printf '%s\n' "$gguf"
    done < <(find "$MODELS_DIR" -maxdepth 5 -type f -name '*.gguf' \
        -not -path '*/.git/*' -print0 2>/dev/null)
  } | awk 'NF && !seen[$0]++' | sort
}

pick_model() {
  local -a models=()
  mapfile -t models < <(find_models)
  if [ "${#models[@]}" -eq 0 ]; then
    return 1
  fi
  if [ -n "$MODEL" ]; then
    printf '%s\n' "$MODEL"
    return 0
  fi
  if [ "${#models[@]}" -eq 1 ]; then
    printf '%s\n' "${models[0]}"
    return 0
  fi
  info "Доступные модели colibri:"
  local i choice
  for i in "${!models[@]}"; do
    printf '  %2d) %s\n' "$((i + 1))" "${models[$i]}"
  done
  if [ ! -t 0 ]; then
    warn "Ввод недоступен: использую первую модель."
    printf '%s\n' "${models[0]}"
    return 0
  fi
  read -r -p "Выберите модель [1]: " choice
  case "$choice" in
    ''|*[!0-9]*) choice=1 ;;
  esac
  if [ "$choice" -lt 1 ] || [ "$choice" -gt "${#models[@]}" ]; then
    choice=1
  fi
  printf '%s\n' "${models[$((choice - 1))]}"
}

probe() {
  local probe_host="$HOST"
  case "$probe_host" in
    0.0.0.0|::|'') probe_host="127.0.0.1" ;;
  esac
  if command -v curl >/dev/null 2>&1; then
    curl -fsS --max-time 2 "http://$probe_host:$PORT/health" >/dev/null 2>&1
  elif command -v wget >/dev/null 2>&1; then
    wget -q -T 2 -O /dev/null "http://$probe_host:$PORT/health" >/dev/null 2>&1
  else
    return 1
  fi
}

# The already-running service owns its token; show it so the phone can connect.
running_api_key() {
  local pid
  pid="$(ss -ltnp 2>/dev/null | awk -v port=":$PORT" '$4 ~ port {print $0}' |
      grep -o 'pid=[0-9]*' | head -n 1 | cut -d= -f2)"
  [ -n "$pid" ] || return 1
  local key
  key="$(tr '\0' '\n' <"/proc/$pid/cmdline" 2>/dev/null |
      awk 'prev=="--api-key"{print; exit} {prev=$0}')"
  if [ -z "$key" ]; then
    key="$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null |
        awk -F= '$1=="COLI_API_KEY"{print $2; exit}')"
  fi
  [ -n "$key" ] && printf '%s\n' "$key"
}

print_connection_info() {
  local ip key
  key="$(running_api_key || true)"
  for ip in $(ip -4 -o addr show scope global 2>/dev/null |
      awk '{print $4}' | cut -d/ -f1); do
    printf '  телефон:   http://%s:%s\n' "$ip" "$PORT"
  done
  printf '  этот ПК:   http://127.0.0.1:%s\n' "$PORT"
  if [ -n "$key" ]; then
    printf '  API-токен: %s\n' "$key"
  else
    printf '  API-токен: не задан (или сервис запущен без --api-key)\n'
  fi
}

ensure_api_key() {
  [ -n "$API_KEY" ] && return 0
  case "$HOST" in
    127.0.0.1|localhost|::1) return 0 ;;
  esac
  if [ -t 0 ] && [ "$ASSUME_YES" -eq 0 ]; then
    read -r -p "API-токен colibri (Enter — сгенерировать): " API_KEY
  fi
  if [ -z "$API_KEY" ]; then
    if command -v openssl >/dev/null 2>&1; then
      API_KEY="$(openssl rand -hex 16)"
    else
      API_KEY="$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    fi
    info "Сгенерирован API-токен colibri: $API_KEY"
  fi
}

start_colibri() {
  local model="$1"
  mkdir -p "$STATE_DIR"
  : >"$LOG_FILE"
  local -a args=(serve --model "$model" --host "$HOST" --port "$PORT")
  if [ -n "$API_KEY" ]; then
    args+=(--api-key "$API_KEY")
  fi
  if [ -n "$ALLOWED_HOSTS" ]; then
    local allowed
    for allowed in $ALLOWED_HOSTS; do
      args+=(--allowed-host "$allowed")
    done
  elif [ "$HOST" != "127.0.0.1" ] && [ "$HOST" != "localhost" ] && [ "$HOST" != "::1" ]; then
    local -a lan_ips=()
    mapfile -t lan_ips < <(ip -4 -o addr show scope global 2>/dev/null |
        awk '{print $4}' | cut -d/ -f1)
    if [ "${#lan_ips[@]}" -eq 0 ]; then
      lan_ips=("*")
      warn "Не удалось определить LAN IP: использую --allowed-host '*'."
    fi
    local ip
    for ip in "${lan_ips[@]}"; do
      args+=(--allowed-host "$ip")
    done
  fi
  info "Запускаю: $COLI_BIN ${args[*]}"
  nohup "$COLI_BIN" "${args[@]}" >>"$LOG_FILE" 2>&1 &
  STARTED_PID=$!
  STARTED_BY_SCRIPT=1
  printf '%s\n' "$STARTED_PID" >"$PID_FILE"

  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    warn "curl/wget не найдены: пропускаю ожидание готовности colibri."
    sleep 2
    return 0
  fi

  local waited=0
  while [ "$waited" -lt "$START_TIMEOUT" ]; do
    if ! kill -0 "$STARTED_PID" 2>/dev/null; then
      warn "colibri завершился при запуске. Последние строки лога:"
      tail -n 25 "$LOG_FILE" >&2
      return 1
    fi
    if probe; then
      info "colibri готов:"
      print_connection_info
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
    if [ $((waited % 10)) -eq 0 ]; then
      printf '  … %s с, лог: %s\n' "$waited" "$LOG_FILE"
    fi
  done
  warn "Модель ещё загружается (${START_TIMEOUT} с). Лог: $LOG_FILE"
  return 0
}

stop_colibri() {
  [ "$STARTED_BY_SCRIPT" -eq 1 ] || return 0
  [ "$KEEP_COLIBRI" -eq 1 ] && return 0
  if [ -n "$STARTED_PID" ] && kill -0 "$STARTED_PID" 2>/dev/null; then
    info "Останавливаю colibri…"
    kill "$STARTED_PID" 2>/dev/null || true
    local waited=0
    while kill -0 "$STARTED_PID" 2>/dev/null && [ "$waited" -lt 10 ]; do
      sleep 1
      waited=$((waited + 1))
    done
    if kill -0 "$STARTED_PID" 2>/dev/null; then
      kill -9 "$STARTED_PID" 2>/dev/null || true
    fi
  elif [ -n "$COLI_BIN" ]; then
    "$COLI_BIN" stop --port "$PORT" >/dev/null 2>&1 || true
  fi
  rm -f "$PID_FILE"
}

trap stop_colibri EXIT INT TERM

find_flutter() {
  if [ -n "$FLUTTER_BIN" ]; then
    [ -x "$FLUTTER_BIN" ] && { printf '%s\n' "$FLUTTER_BIN"; return 0; }
    return 1
  fi
  local candidate
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter
    return 0
  fi
  for candidate in \
    "$HOME/tools/flutter/bin/flutter" \
    "$HOME/flutter/bin/flutter" \
    "$HOME/development/flutter/bin/flutter" \
    "$HOME/.local/share/flutter/bin/flutter" \
    "$HOME/snap/flutter/common/flutter/bin/flutter" \
    "/opt/flutter/bin/flutter"; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# Flutter's Linux build expects clang/clang++. A local, sudo-free LLVM tree
# (see README) is used when the system compiler is not installed.
prepare_local_clang() {
  local root
  for root in \
    "$HOME/tools/clang-root" \
    "$HOME/.local/clang-root" \
    "/opt/clang-root"; do
    if [ -x "$root/usr/bin/clang" ] && [ -x "$root/usr/bin/clang++" ]; then
      export PATH="$root/usr/bin:$PATH"
      export LD_LIBRARY_PATH="$root/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      return 0
    fi
  done
  return 1
}

find_coli_bin() {
  if [ -n "$APP_BIN" ]; then
    [ -x "$APP_BIN" ] || { fail "LM Chat не исполняется: $APP_BIN"; return 1; }
    printf '%s\n' "$APP_BIN"
    return 0
  fi
  local candidate
  for candidate in \
    "$ROOT/build/linux/x64/release/bundle/lm_chat" \
    "$ROOT/build/linux/x64/profile/bundle/lm_chat" \
    "$ROOT/build/linux/x64/debug/bundle/lm_chat"; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

launch_app() {
  local app
  if app="$(find_coli_bin)"; then
    info "Запускаю LM Chat: $app"
    "$app"
    return 0
  fi
  local flutter
  if flutter="$(find_flutter)"; then
    prepare_local_clang || true
    info "Готовая сборка не найдена, запускаю через Flutter (debug)…"
    (cd "$ROOT" && "$flutter" run -d linux)
    return 0
  fi
  fail "LM Chat не собран. Соберите: cd \"$ROOT\" && flutter build linux --release"
  return 1
}

if [ "$NO_COLIBRI" -eq 0 ]; then
  if COLI_BIN="$(find_coli)"; then
    info "Найден colibri: $COLI_BIN"
  else
    warn "colibri не найден. Укажите --coli PATH или установите colibri."
  fi

  if [ -n "$COLI_BIN" ]; then
    if [ ! -d "$MODELS_DIR" ]; then
      warn "Каталог моделей не найден: $MODELS_DIR"
    fi
    if probe; then
      info "colibri уже запущен:"
      print_connection_info
    else
      local_answer="n"
      if [ "$ASSUME_YES" -eq 1 ]; then
        local_answer="y"
      elif [ -t 0 ]; then
        read -r -p "Запустить сервис colibri? [Y/n] " local_answer
        [ -z "$local_answer" ] && local_answer="y"
      fi
      case "$local_answer" in
        y|Y|yes|YES|да|Да|д)
          if MODEL="$(pick_model)"; then
            ensure_api_key
            start_colibri "$MODEL" || true
          else
            warn "Модели не найдены в $MODELS_DIR. Укажите --models-dir DIR."
          fi
          ;;
        *)
          info "colibri не запускаю."
          ;;
      esac
    fi
  fi
fi

launch_app
exit $?
