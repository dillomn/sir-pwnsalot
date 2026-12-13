#!/usr/bin/env bash
#
# install-client.sh — set up the event-driven uploader on the pwnagotchi.
#
# Run this ON the pwnagotchi (as root). It installs hcxtools, copies the
# client into place, and installs the pwna-watch systemd service so handshakes
# phone home automatically whenever the device is online.
#
#   sudo ./install-client.sh
#   sudo CLIENT_DIR=/root/pwna-client ./install-client.sh   # custom location
#
# ----------------------------------------------------------------------------
# AUTHORIZED USE ONLY: only upload handshakes for networks you own or are
# permitted to test.
# ----------------------------------------------------------------------------
set -euo pipefail

CLIENT_DIR="${CLIENT_DIR:-/root/pwna-client}"
SERVICE_NAME="pwna-watch"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

say()  { printf '\033[1;36m[*]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[xx]\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo ./install-client.sh)"

if command -v apt-get >/dev/null 2>&1; then
  say "installing hcxtools / curl / ssh client..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y hcxtools curl openssh-client
else
  warn "apt-get not found — ensure hcxtools, curl and ssh are installed."
fi

say "installing client into ${CLIENT_DIR}"
mkdir -p "$CLIENT_DIR"
cp "$SRC_DIR/pwna-upload.sh" "$SRC_DIR/pwna-watch.sh" "$SRC_DIR/.env.example" "$CLIENT_DIR/"
chmod +x "$CLIENT_DIR/pwna-upload.sh" "$CLIENT_DIR/pwna-watch.sh"

if [ ! -f "$CLIENT_DIR/.env" ]; then
  cp "$CLIENT_DIR/.env.example" "$CLIENT_DIR/.env"
  chmod 600 "$CLIENT_DIR/.env"
  warn "created ${CLIENT_DIR}/.env from the template — EDIT IT before the"
  warn "service will work (set PWNA_API_KEY and how to reach the server)."
fi

say "installing systemd unit /etc/systemd/system/${SERVICE_NAME}.service"
sed "s#/root/pwna-client#${CLIENT_DIR}#g" "$SRC_DIR/pwna-watch.service" \
  > "/etc/systemd/system/${SERVICE_NAME}.service"
systemctl daemon-reload

# Only auto-start if .env has been filled in (no placeholder key left).
if grep -q 'paste-the-server-key-here' "$CLIENT_DIR/.env"; then
  warn "not starting yet — edit ${CLIENT_DIR}/.env, then run:"
  warn "    sudo systemctl enable --now ${SERVICE_NAME}"
else
  systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || true
  systemctl restart "$SERVICE_NAME"
  ok "service '${SERVICE_NAME}' running — handshakes upload whenever the device is online."
fi

echo
say "status: systemctl status ${SERVICE_NAME}"
say "logs:   journalctl -u ${SERVICE_NAME} -f"
ok "done."
