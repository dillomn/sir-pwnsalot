# pwna-server

A small service that receives WPA handshakes from a
[pwnagotchi](https://pwnagotchi.ai), runs [hashcat](https://hashcat.net)
against them, and hands back the cracked passwords. Ships with a one-command
installer, a systemd service, and a pwnagotchi-side uploader.

> **⚠️ Authorized use only.** Only capture and upload handshakes for networks
> you own or are explicitly permitted to test. You are responsible for
> complying with the law where you are. (Built/tested against the author's own
> `Brooks37` network.)

## Quick start

On the **server** (the box that will crack — Debian/Ubuntu/Kali/Pi OS):

```bash
git clone https://github.com/dillomn/sir-pwnsalot.git
cd sir-pwnsalot
sudo ./install.sh          # installs deps, service, generates an API key
sudo ./get-wordlist.sh     # downloads rockyou.txt
```

On the **pwnagotchi** (copy the `client/` folder over):

```bash
cd client
sudo ./install-client.sh   # installs hcxtools + the event-driven watcher service
sudo nano /root/pwna-client/.env   # paste the API key, set how to reach the server
sudo systemctl enable --now pwna-watch
```

The `pwna-watch` service phones home **whenever the device is online** — it
flushes handshakes the moment the server becomes reachable (e.g. Tailscale/SSH
comes up) and keeps sending new captures while connected. Prefer a manual run
or a cron poll instead? See [TUTORIAL.md](TUTORIAL.md). Ad-hoc commands:

```bash
./pwna-upload.sh test      # check connectivity
./pwna-upload.sh           # convert + upload new handshakes now
./pwna-upload.sh results   # read cracked PSKs
```

**→ Full walkthrough with every option explained: [TUTORIAL.md](TUTORIAL.md).**

## Configuration (`.env`)

The server reads all config from `/opt/pwna-server/.env` (created by
`install.sh` from [`.env.example`](.env.example)):

| Variable          | Default                  | Meaning |
|-------------------|--------------------------|---------|
| `PWNA_API_KEY`    | *(generated)*            | Shared secret; clients send it as `X-API-Key` |
| `PWNA_BIND`       | `127.0.0.1`              | Listen address (loopback = off the network) |
| `PWNA_PORT`       | `8080`                   | Listen port |
| `PWNA_UPLOAD_DIR` | `/captures`              | Uploads + `found.pot` |
| `PWNA_WORDLIST`   | `/wordlists/rockyou.txt` | Wordlist hashcat uses |

Override any of them at install time, e.g.
`sudo PWNA_PORT=9000 PWNA_BIND=0.0.0.0 ./install.sh`. Edit `.env` and
`sudo systemctl restart pwna-server` to change later. The client's own
variables live in [`client/.env.example`](client/.env.example).

## API (header `X-API-Key: <PWNA_API_KEY>`)

| Method | Path       | What |
|--------|------------|------|
| GET    | `/health`  | status + whether the wordlist is present (no key needed) |
| POST   | `/upload`  | multipart `file=<name>.22000` → starts hashcat |
| GET    | `/results` | returns the `found.pot` (cracked PSKs) |

## Scripts

| Script | Where it runs | What it does |
|--------|---------------|--------------|
| `install.sh` | server | Install/upgrade the service (idempotent; keeps your `.env`) |
| `get-wordlist.sh` | server | Download rockyou.txt (or a custom `URL`) |
| `uninstall.sh` | server | Remove the service (`PURGE_DATA=1` also wipes captures) |
| `client/install-client.sh` | pwnagotchi | Install hcxtools + the `pwna-watch` service |
| `client/pwna-watch.sh` | pwnagotchi | Event-driven daemon: upload whenever the server is reachable |
| `client/pwna-upload.sh` | pwnagotchi | Convert `.pcap`→`.22000` and upload; `results`/`test` subcommands |
| `deploy.mjs` | author's homelab | Remote-deploy to VM02 over SSH (not needed for a normal install) |

## Maintainer note

Dev/git home is ORB (`~/pwna-server`, `cdc pwna-server`); the author's instance
runs on VM02 and is deployed with `node deploy.mjs`. Everyone else uses
`install.sh` directly on their server.
