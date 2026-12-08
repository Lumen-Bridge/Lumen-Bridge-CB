#!/usr/bin/env bash
#
# Stops the colibri LM Studio-compatible proxy ("bridge") and the colibri
# engine it started. The Colibri Control panel keeps running unless --panel
# is passed.
#
# Usage:
#   stop-colibri.sh [--panel] [--keep-enabled]
#
#   --panel         also stop the Colibri Control panel
#   --keep-enabled  do not disable the proxy service in systemd
#
set -euo pipefail

STOP_PANEL=0
KEEP_ENABLED=0
for arg in "$@"; do
  case "$arg" in
    --panel) STOP_PANEL=1 ;;
    --keep-enabled) KEEP_ENABLED=1 ;;
    -h|--help)
      sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

info() { printf '\033[1;36m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*" >&2; }

# The proxy service runs start-official.sh and owns the engine process.
info 'Stopping the colibri proxy (bridge)…'
systemctl --user stop lm-colibri-proxy.service 2>/dev/null || true
if [ "$KEEP_ENABLED" = 0 ]; then
  systemctl --user disable lm-colibri-proxy.service >/dev/null 2>&1 || true
fi

# Stop the engine explicitly too; this also works when the proxy was started
# outside systemd.
COLI="${COLI_BIN:-$HOME/colibri/c/coli}"
if [ ! -x "$COLI" ]; then
  COLI="$(command -v coli 2>/dev/null || true)"
fi
if [ -n "$COLI" ]; then
  "$COLI" stop --port "${COLI_BACKEND_PORT:-8011}" >/dev/null 2>&1 || true
fi

# Fallback for processes that escaped the service cgroup.
pkill -f '^python3 .*colibri_lmstudio_proxy\.py' 2>/dev/null || true
sleep 1

if [ "$STOP_PANEL" = 1 ]; then
  info 'Stopping the Colibri Control panel…'
  systemctl --user stop colibri-control.service 2>/dev/null || true
fi

echo
if ss -ltn 2>/dev/null | grep -qE ':(8000|8011)\b'; then
  warn 'Port 8000 or 8011 is still listening.'
else
  info 'Bridge and colibri server are stopped.'
fi
if [ "$STOP_PANEL" = 1 ]; then
  if systemctl --user is-active --quiet colibri-control.service; then
    warn 'Colibri Control is still active.'
  else
    info 'Colibri Control is stopped.'
  fi
fi
