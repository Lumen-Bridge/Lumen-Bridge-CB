#!/usr/bin/env bash
#
# Installs Colibri Control as a systemd user service from this checkout.
# It does not overwrite an existing ~/.config/colibri-control/config.json.
#
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/colibri-control"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
CONFIG="$CONFIG_DIR/config.json"

mkdir -p "$CONFIG_DIR" "$UNIT_DIR" "${XDG_STATE_HOME:-$HOME/.local/state}/colibri-control"
chmod 700 "$CONFIG_DIR"
if [ ! -f "$CONFIG" ]; then
  install -m 600 "$ROOT/config.example.json" "$CONFIG"
  echo "Created $CONFIG — set auth.password and relay settings."
fi

cat > "$UNIT_DIR/colibri-control.service" <<UNIT
[Unit]
Description=Colibri Control local panel
After=network-online.target

[Service]
Type=simple
ExecStart=$ROOT/run.sh
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
UNIT

systemctl --user daemon-reload
systemctl --user enable --now colibri-control.service
echo "Colibri Control: http://$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("host","127.0.0.1"))' "$CONFIG"):$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("port",8799))' "$CONFIG")"
