#!/usr/bin/env bash
#
# uninstall.sh — remove the pwna-server service.
#
#   sudo ./uninstall.sh            # stop + remove service and install dir
#   sudo PURGE_DATA=1 ./uninstall.sh   # also delete captures + wordlists
#
set -euo pipefail
PREFIX="${PREFIX:-/opt/pwna-server}"
SERVICE_NAME="pwna-server"

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)"; exit 1; }

echo "[*] stopping ${SERVICE_NAME}"
systemctl disable --now "$SERVICE_NAME" 2>/dev/null || true
rm -f "/etc/systemd/system/${SERVICE_NAME}.service"
systemctl daemon-reload

# read data dirs from .env before removing the prefix
UP=""; WL=""
if [ -f "$PREFIX/.env" ]; then
  UP="$(grep -E '^PWNA_UPLOAD_DIR=' "$PREFIX/.env" | cut -d= -f2-)"
  WL="$(grep -E '^PWNA_WORDLIST=' "$PREFIX/.env" | cut -d= -f2-)"
fi

echo "[*] removing ${PREFIX}"
rm -rf "$PREFIX"

if [ "${PURGE_DATA:-0}" = "1" ]; then
  [ -n "$UP" ] && { echo "[*] removing captures dir $UP"; rm -rf "$UP"; }
  [ -n "$WL" ] && { echo "[*] removing wordlist dir $(dirname "$WL")"; rm -rf "$(dirname "$WL")"; }
fi

echo "[ok] pwna-server removed."
