# pwna-server

Handshake-cracking receiver for a pwnagotchi. The device captures WPA
handshakes, converts them to hashcat's `.22000` format, uploads them here,
and the server runs `hashcat -m 22000` against a wordlist.

**Authorized use only** — crack handshakes for networks you own or are
permitted to test (originally built/tested against `Brooks37`).

## Where it lives

- **Dev/git home:** ORB (`~/pwna-server`) — open with `cdc pwna-server`.
- **Runs on:** VM02 (`192.168.1.197`) at `/opt/pwna-server`, as the
  `pwna-server` systemd service (gunicorn), bound to `127.0.0.1:8080`.

## Deploy

```bash
cd ~/pwna-server
DRYRUN=1 node deploy.mjs   # preview
node deploy.mjs            # ship + (re)install the service on VM02
```

`deploy.mjs` stages the git-tracked files to VM02, creates/syncs the venv,
installs the systemd unit, seeds `/opt/pwna-server/.env` (generating a random
`PWNA_API_KEY` on first deploy), ensures `/captures` + `/wordlists`, and
restarts the service. It never overwrites an existing `.env`.

## Wordlist

Not shipped (it's large and not git-tracked). Drop one at
`/wordlists/rockyou.txt` on VM02, or point `PWNA_WORDLIST` elsewhere in
`.env`. Until then `/upload` returns `503`.

## API (header `X-API-Key: <PWNA_API_KEY>`)

| Method | Path       | What |
|--------|------------|------|
| GET    | `/health`  | status + whether the wordlist is present (no key needed) |
| POST   | `/upload`  | multipart `file=<name>.22000` → starts hashcat |
| GET    | `/results` | returns the `found.pot` (cracked PSKs) |

## How the pwnagotchi reaches it

The service binds `127.0.0.1` so the cracker isn't exposed on the network.
The device opens an SSH local-forward to VM02 and POSTs to the forwarded port,
e.g.:

```bash
ssh -N -L 8080:127.0.0.1:8080 dillon@192.168.1.197 &
curl -H "X-API-Key: $KEY" -F "file=@handshake.22000" http://127.0.0.1:8080/upload
curl -H "X-API-Key: $KEY" http://127.0.0.1:8080/results
```

To expose it directly over Tailscale instead, set `PWNA_BIND` to VM02's
tailnet IP (or `0.0.0.0`) in `.env` and redeploy.
