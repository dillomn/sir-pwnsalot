#!/usr/bin/env bash
#
# pwna-upload.sh — pwnagotchi-side uploader for pwna-server.
#
# Converts captured WPA handshakes (.pcap) to hashcat .22000 format and uploads
# them to the server, which runs hashcat against them. Runs on the pwnagotchi.
#
# Usage:
#   ./pwna-upload.sh            # convert + upload any new handshakes
#   ./pwna-upload.sh results    # print cracked PSKs from the server
#   ./pwna-upload.sh test       # just hit /health
#
# Config comes from a .env next to this script (copy .env.example). Cron it:
#   */15 * * * * /root/pwna-upload.sh >> /var/log/pwna-upload.log 2>&1
#
# ----------------------------------------------------------------------------
# AUTHORIZED USE ONLY: only upload handshakes for networks you own or are
# permitted to test.
# ----------------------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$SCRIPT_DIR/.env" ] && { set -a; . "$SCRIPT_DIR/.env"; set +a; }

: "${PWNA_API_KEY:?set PWNA_API_KEY in .env}"
PWNA_URL="${PWNA_URL:-http://127.0.0.1:8080}"
PWNA_HANDSHAKE_DIR="${PWNA_HANDSHAKE_DIR:-/root/handshakes}"
STATE_FILE="${PWNA_STATE_FILE:-$SCRIPT_DIR/.uploaded}"
TUNNEL_PID=""

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

cleanup() { [ -n "$TUNNEL_PID" ] && kill "$TUNNEL_PID" 2>/dev/null || true; }
trap cleanup EXIT

open_tunnel() {
  [ -n "${PWNA_SSH_HOST:-}" ] || return 0
  local lp="${PWNA_LOCAL_PORT:-8080}" sp="${PWNA_SERVER_PORT:-8080}"
  log "[*] opening SSH tunnel ${lp} -> ${PWNA_SSH_HOST}:127.0.0.1:${sp}"
  ssh -f -N -o ExitOnForwardFailure=yes -o ConnectTimeout=10 \
      -p "${PWNA_SSH_PORT:-22}" \
      -L "${lp}:127.0.0.1:${sp}" \
      "${PWNA_SSH_USER:-root}@${PWNA_SSH_HOST}"
  TUNNEL_PID="$(pgrep -nf "ssh -f -N.*-L ${lp}:127.0.0.1:${sp}")" || true
  PWNA_URL="http://127.0.0.1:${lp}"
  sleep 1
}

api() { curl -fsS -H "X-API-Key: ${PWNA_API_KEY}" "$@"; }

cmd_test() {
  open_tunnel
  log "[*] GET ${PWNA_URL}/health"
  curl -fsS "${PWNA_URL}/health"; echo
}

cmd_results() {
  open_tunnel
  api "${PWNA_URL}/results" || { log "[!] no results yet"; return 0; }
  echo
}

cmd_upload() {
  command -v hcxpcapngtool >/dev/null 2>&1 || {
    log "[xx] hcxpcapngtool not found — install hcxtools on the pwnagotchi"; exit 1; }

  open_tunnel
  touch "$STATE_FILE"
  local tmp sent=0 total=0
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"; cleanup' EXIT

  shopt -s nullglob
  for pcap in "$PWNA_HANDSHAKE_DIR"/*.pcap "$PWNA_HANDSHAKE_DIR"/*.cap; do
    total=$((total+1))
    local base; base="$(basename "$pcap")"
    grep -qxF "$base" "$STATE_FILE" && continue   # already uploaded

    local out="$tmp/${base%.*}.22000"
    if ! hcxpcapngtool -o "$out" "$pcap" >/dev/null 2>&1 || [ ! -s "$out" ]; then
      continue   # no usable handshake in this capture
    fi

    if api -o /dev/null -w '%{http_code}' \
         -F "file=@${out};filename=$(basename "$out")" \
         "${PWNA_URL}/upload" | grep -q '^200$'; then
      echo "$base" >> "$STATE_FILE"
      sent=$((sent+1))
      log "[+] uploaded $base"
    else
      log "[!] upload failed for $base"
    fi
  done
  log "[*] done: ${sent} new handshake(s) uploaded (scanned ${total} capture file(s))"
}

case "${1:-upload}" in
  upload)  cmd_upload ;;
  results) cmd_results ;;
  test)    cmd_test ;;
  *) echo "usage: $0 [upload|results|test]"; exit 2 ;;
esac
