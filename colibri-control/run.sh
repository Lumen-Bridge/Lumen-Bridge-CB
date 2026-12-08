#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p "$HOME/.local/state/colibri-control"
exec python3 "$PWD/app.py" >>"$HOME/.local/state/colibri-control/control.log" 2>&1
