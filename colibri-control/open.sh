#!/usr/bin/env bash
set -euo pipefail
systemctl --user start colibri-control.service 2>/dev/null || true
URL="http://127.0.0.1:8799"
for _ in $(seq 1 40); do
  if curl -fsS -m 1 "$URL/api/health" >/dev/null 2>&1; then
    exec firefox "$URL"
  fi
  sleep 0.15
done
exec firefox "$URL"
