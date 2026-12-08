#!/usr/bin/env bash
#
# Starts the colibri LM Studio-compatible proxy ("bridge") and the Colibri
# Control panel. The proxy starts a model on demand.
#
# Usage:
#   start-colibri.sh [--no-panel] [--no-enable]
#
#   --no-panel   do not start the Colibri Control panel
#   --no-enable  do not enable the proxy service at login
#
set -euo pipefail

START_PANEL=1
ENABLE=1
for arg in "$@"; do
  case "$arg" in
    --no-panel) START_PANEL=0 ;;
    --no-enable) ENABLE=0 ;;
    -h|--help)
      sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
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

info 'Starting the colibri proxy (bridge)…'
systemctl --user start lm-colibri-proxy.service
if [ "$ENABLE" = 1 ]; then
  systemctl --user enable lm-colibri-proxy.service >/dev/null 2>&1 || true
fi

if [ "$START_PANEL" = 1 ]; then
  info 'Starting the Colibri Control panel…'
  systemctl --user start colibri-control.service
fi

# Wait for the HTTP listeners instead of sleeping blindly.
ready=0
for _ in $(seq 1 30); do
  if ss -ltn 2>/dev/null | grep -qE ':8000\b'; then
    ready=1
    break
  fi
  sleep 0.5
done

echo
if [ "$ready" = 1 ]; then
  info 'Bridge is listening on port 8000.'
else
  warn 'The bridge did not open port 8000. Check: systemctl --user status lm-colibri-proxy.service'
fi
if [ "$START_PANEL" = 1 ]; then
  if systemctl --user is-active --quiet colibri-control.service; then
    info 'Colibri Control: http://127.0.0.1:8799/'
  else
    warn 'Colibri Control did not start. Check: systemctl --user status colibri-control.service'
  fi
fi
