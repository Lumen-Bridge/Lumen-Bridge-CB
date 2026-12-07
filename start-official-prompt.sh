#!/usr/bin/env bash
#
# Login prompt for niri/XDG autostart: asks whether to start
# ./start-official.sh (colibri + LM Studio-compatible proxy).
#
# Installed as ~/.config/autostart/colibri-lmchat.desktop.
# Manual test:
#   ./start-official-prompt.sh --yes
#   ./start-official-prompt.sh --no

set -u

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/lm-chat"
LOG="$STATE_DIR/autostart.log"
LOCK="$STATE_DIR/autostart.lock"
PROXY_URL="http://127.0.0.1:8000"

mkdir -p "$STATE_DIR"

# One prompt at a time.
exec 9>"$LOCK"
if command -v flock >/dev/null 2>&1; then
  flock -n 9 || exit 0
fi

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$LOG"
}

already=0
if command -v curl >/dev/null 2>&1 &&
   curl -fsS --max-time 2 "$PROXY_URL/health" >/dev/null 2>&1; then
  already=1
  touch "$STATE_DIR/proxy-enabled"
fi

# The graphical session needs a moment after login.
sleep 3

if [ "$already" -eq 1 ]; then
  prompt_text='Сервис colibri уже запущен.\n\nПерезапустить его?'
  ok_label='Перезапустить'
  cancel_label='Оставить'
else
  prompt_text='Запустить colibri и LM Chat?\n\nБудет выполнен start-official.sh.'
  ok_label='Запустить'
  cancel_label='Не сейчас'
fi

answer=1
case "${1:-}" in
  --yes) answer=0 ;;
  --no)  answer=1 ;;
  *)
    if command -v zenity >/dev/null 2>&1; then
      zenity --question \
        --title='LM Chat / colibri' \
        --text="$prompt_text" \
        --ok-label="$ok_label" \
        --cancel-label="$cancel_label" \
        --timeout=30
      answer=$?
    else
      log "zenity not found; not starting"
      answer=1
    fi
    ;;
esac

if [ "$answer" -ne 0 ]; then
  if [ "$already" -eq 0 ]; then
    rm -f "$STATE_DIR/proxy-enabled"
  fi
  log "declined (answer=$answer, already=$already)"
  exit 0
fi

touch "$STATE_DIR/proxy-enabled"
if systemctl --user cat lm-colibri-proxy.service >/dev/null 2>&1; then
  log "starting lm-colibri-proxy.service"
  systemctl --user restart lm-colibri-proxy.service >>"$LOG" 2>&1 || {
    log "systemctl restart failed; falling back to nohup"
    nohup "$ROOT/start-official.sh" >>"$LOG" 2>&1 9>&- &
  }
else
  if command -v ss >/dev/null 2>&1 && ss -ltn 2>/dev/null | grep -q ':8000 '; then
    log "port 8000 is already busy; not starting"
    exit 0
  fi
  log "starting $ROOT/start-official.sh (no systemd unit)"
  nohup "$ROOT/start-official.sh" >>"$LOG" 2>&1 9>&- &
fi
command -v notify-send >/dev/null 2>&1 &&
  notify-send 'LM Chat / colibri' 'Сервис запускается…' >/dev/null 2>&1 || true
exit 0
