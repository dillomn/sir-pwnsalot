#!/usr/bin/env bash
#
# pwna-watch.sh — event-driven uploader daemon for the pwnagotchi.
#
# Instead of polling on a fixed cron schedule, this watches for the server
# becoming reachable (e.g. the moment Tailscale / the SSH tunnel comes up) and
# flushes any pending handshakes immediately. While online it re-checks for
# newly captured handshakes periodically; while offline it just waits quietly
# and probes for reconnection. Run it under systemd (see pwna-watch.service).
#
# Config is shared with pwna-upload.sh via the .env next to this script.
# Extra knobs (optional):
#   PWNA_WATCH_ONLINE_INTERVAL   seconds between flushes while online   (default 120)
#   PWNA_WATCH_OFFLINE_INTERVAL  seconds between reconnect probes       (default 20)
#
# ----------------------------------------------------------------------------
# AUTHORIZED USE ONLY: only upload handshakes for networks you own or are
# permitted to test.
# ----------------------------------------------------------------------------
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$SCRIPT_DIR/.env" ] && { set -a; . "$SCRIPT_DIR/.env"; set +a; }

PWNA_URL="${PWNA_URL:-http://127.0.0.1:8080}"
ONLINE_INTERVAL="${PWNA_WATCH_ONLINE_INTERVAL:-120}"
OFFLINE_INTERVAL="${PWNA_WATCH_OFFLINE_INTERVAL:-20}"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

# Can we reach the server right now? Cheap probe, no tunnel teardown churn:
#  - SSH-tunnel mode: can we open a TCP connection to the SSH host/port?
#  - direct/Tailscale mode: does /health answer?
reachable() {
  if [ -n "${PWNA_SSH_HOST:-}" ]; then
    timeout 5 bash -c ">/dev/tcp/${PWNA_SSH_HOST}/${PWNA_SSH_PORT:-22}" 2>/dev/null
  else
    curl -fsS --max-time 5 "${PWNA_URL}/health" >/dev/null 2>&1
  fi
}

log "[*] pwna-watch starting (online=${ONLINE_INTERVAL}s offline=${OFFLINE_INTERVAL}s)"
state="unknown"

while true; do
  if reachable; then
    if [ "$state" != "online" ]; then
      log "[+] server reachable — flushing handshakes"
      state="online"
    fi
    # pwna-upload.sh opens/closes its own tunnel and only sends new captures.
    "$SCRIPT_DIR/pwna-upload.sh" upload || log "[!] upload run returned an error"
    sleep "$ONLINE_INTERVAL"
  else
    if [ "$state" != "offline" ]; then
      log "[-] server not reachable — waiting for connectivity"
      state="offline"
    fi
    sleep "$OFFLINE_INTERVAL"
  fi
done
