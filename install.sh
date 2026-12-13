#!/usr/bin/env bash
#
# install.sh — portable installer for pwna-server.
#
# Run this ON the machine that will do the cracking (Debian/Ubuntu/Kali/
# Raspberry Pi OS). It installs dependencies, sets up a Python venv, writes
# the systemd service, creates a .env, and starts everything.
#
#   sudo ./install.sh
#
# Override any default with an env var, e.g.:
#   sudo PREFIX=/opt/pwna-server PWNA_PORT=9000 PWNA_BIND=0.0.0.0 ./install.sh
#   sudo PWNA_API_KEY=my-own-secret ./install.sh   # else one is generated
#
# ----------------------------------------------------------------------------
# AUTHORIZED USE ONLY. This cracks WPA handshakes. Only upload handshakes for
# networks you own or have written permission to test. You are responsible for
# complying with the laws in your jurisdiction.
# ----------------------------------------------------------------------------
set -euo pipefail

# ---- config (override via env) ---------------------------------------------
PREFIX="${PREFIX:-/opt/pwna-server}"
PWNA_BIND="${PWNA_BIND:-127.0.0.1}"
PWNA_PORT="${PWNA_PORT:-8080}"
PWNA_UPLOAD_DIR="${PWNA_UPLOAD_DIR:-/captures}"
PWNA_WORDLIST="${PWNA_WORDLIST:-/wordlists/rockyou.txt}"
PWNA_API_KEY="${PWNA_API_KEY:-}"
SERVICE_NAME="pwna-server"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

say()  { printf '\033[1;36m[*]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[xx]\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Please run as root (sudo ./install.sh)."

# ---- dependencies ----------------------------------------------------------
if command -v apt-get >/dev/null 2>&1; then
  say "installing system packages (hashcat, hcxtools, python venv)..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y hashcat hcxtools python3-venv python3-full openssl curl
else
  warn "apt-get not found. Install these yourself first: hashcat hcxtools python3-venv openssl curl"
fi

# ---- files -----------------------------------------------------------------
say "installing into ${PREFIX}"
mkdir -p "$PREFIX"
cp "$SCRIPT_DIR/app.py" "$SCRIPT_DIR/requirements.txt" "$SCRIPT_DIR/.env.example" "$PREFIX/"

# ---- venv ------------------------------------------------------------------
if [ ! -x "$PREFIX/venv/bin/gunicorn" ]; then
  say "creating virtualenv + installing requirements..."
  python3 -m venv "$PREFIX/venv"
  "$PREFIX/venv/bin/pip" install --upgrade pip >/dev/null
  "$PREFIX/venv/bin/pip" install -r "$PREFIX/requirements.txt"
else
  say "venv present, syncing requirements..."
  "$PREFIX/venv/bin/pip" install -r "$PREFIX/requirements.txt" >/dev/null
fi

# ---- .env ------------------------------------------------------------------
if [ ! -f "$PREFIX/.env" ]; then
  say "writing ${PREFIX}/.env"
  [ -n "$PWNA_API_KEY" ] || PWNA_API_KEY="$(openssl rand -hex 24)"
  cat > "$PREFIX/.env" <<EOF
PWNA_API_KEY=${PWNA_API_KEY}
PWNA_BIND=${PWNA_BIND}
PWNA_PORT=${PWNA_PORT}
PWNA_UPLOAD_DIR=${PWNA_UPLOAD_DIR}
PWNA_WORDLIST=${PWNA_WORDLIST}
EOF
  chmod 600 "$PREFIX/.env"
else
  warn "keeping existing ${PREFIX}/.env (delete it to regenerate)"
  # shellcheck disable=SC1090
  set -a; . "$PREFIX/.env"; set +a
fi

# ---- data dirs -------------------------------------------------------------
mkdir -p "$PWNA_UPLOAD_DIR" "$(dirname "$PWNA_WORDLIST")"

# ---- systemd unit ----------------------------------------------------------
say "installing systemd unit /etc/systemd/system/${SERVICE_NAME}.service"
cat > "/etc/systemd/system/${SERVICE_NAME}.service" <<EOF
[Unit]
Description=pwna-server — pwnagotchi handshake-cracking receiver
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${PREFIX}
EnvironmentFile=${PREFIX}/.env
ExecStart=${PREFIX}/venv/bin/gunicorn --workers 2 --bind \${PWNA_BIND}:\${PWNA_PORT} app:app
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
ProtectControlGroups=true
ProtectKernelTunables=true

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || true
systemctl restart "$SERVICE_NAME"
sleep 1

# ---- report ----------------------------------------------------------------
echo
if systemctl is-active --quiet "$SERVICE_NAME"; then
  ok "service '${SERVICE_NAME}' is running on ${PWNA_BIND}:${PWNA_PORT}"
else
  die "service failed to start — check: journalctl -u ${SERVICE_NAME} -e"
fi

if [ -f "$PWNA_WORDLIST" ]; then
  ok "wordlist present: ${PWNA_WORDLIST}"
else
  warn "wordlist missing at ${PWNA_WORDLIST} — uploads return 503 until you add one."
  warn "  run:  sudo ./get-wordlist.sh        (downloads rockyou.txt)"
fi

echo
ok "API key (give this to the pwnagotchi client as PWNA_API_KEY):"
grep '^PWNA_API_KEY=' "$PREFIX/.env" | sed 's/^/    /'
echo
say "health check:  curl -s http://${PWNA_BIND}:${PWNA_PORT}/health"
say "logs:          journalctl -u ${SERVICE_NAME} -f"
ok "done."
