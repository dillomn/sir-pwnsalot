#!/usr/bin/env bash
#
# get-wordlist.sh — download rockyou.txt to the path pwna-server expects.
#
#   sudo ./get-wordlist.sh
#   sudo DEST=/wordlists/rockyou.txt ./get-wordlist.sh
#   sudo URL=https://example/your-wordlist.txt DEST=/wordlists/custom.txt ./get-wordlist.sh
#
# Defaults read PWNA_WORDLIST from /opt/pwna-server/.env if present.
#
set -euo pipefail
PREFIX="${PREFIX:-/opt/pwna-server}"

# Figure out the destination (CLI env > .env > default).
if [ -z "${DEST:-}" ] && [ -f "$PREFIX/.env" ]; then
  DEST="$(grep -E '^PWNA_WORDLIST=' "$PREFIX/.env" | cut -d= -f2- || true)"
fi
DEST="${DEST:-/wordlists/rockyou.txt}"

# A widely-mirrored copy of rockyou.txt (~133 MB). Override with URL=...
URL="${URL:-https://github.com/brannondorsey/naive-hashcat/releases/download/data/rockyou.txt}"

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo) so it can write $DEST"; exit 1; }

if [ -f "$DEST" ]; then
  echo "[ok] already present: $DEST ($(du -h "$DEST" | cut -f1))"
  exit 0
fi

mkdir -p "$(dirname "$DEST")"
echo "[*] downloading wordlist -> $DEST"
echo "    from $URL"
if command -v curl >/dev/null 2>&1; then
  curl -fL --progress-bar "$URL" -o "$DEST.part"
else
  wget -q --show-progress "$URL" -O "$DEST.part"
fi
mv "$DEST.part" "$DEST"
echo "[ok] wordlist ready: $DEST ($(du -h "$DEST" | cut -f1))"
echo "[*] (no restart needed — the server checks for it per upload)"
