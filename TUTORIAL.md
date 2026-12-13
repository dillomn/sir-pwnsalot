# pwna-server — full setup tutorial

This walks you through standing up **pwna-server** from scratch: a small
service that receives WPA handshakes from a [pwnagotchi](https://pwnagotchi.ai)
and runs [hashcat](https://hashcat.net) against them, plus the client that runs
on the pwnagotchi to send captures over.

> ### ⚠️ Authorized use only
> This tool cracks Wi‑Fi handshakes. Only ever capture and upload handshakes
> for networks **you own** or have **explicit written permission** to test.
> Cracking other people's networks is illegal in most places. You are
> responsible for staying within the law where you are.

---

## 0. What you need

- **A server** — any always-on Debian/Ubuntu/Kali/Raspberry Pi OS box with a
  CPU (a GPU is nice but not required). This does the cracking. On a homelab
  VM is ideal.
- **A pwnagotchi** (or anything that produces `.pcap`/`.cap` handshake files).
- Network reachability from the pwnagotchi to the server — covered in step 3.

The two halves:

```
  pwnagotchi                         server (pwna-server)
  ┌───────────────┐   .22000 upload  ┌──────────────────────┐
  │ pwna-upload.sh│ ───────────────► │ /upload → hashcat     │
  │ (this repo:   │ ◄─────────────── │ /results ← found.pot  │
  │  client/)     │   cracked PSKs   │ systemd service       │
  └───────────────┘                  └──────────────────────┘
```

---

## 1. Install the server

On the server, clone this repo and run the installer:

```bash
git clone https://github.com/dillomn/sir-pwnsalot.git
cd sir-pwnsalot
sudo ./install.sh
```

That will:

1. install `hashcat`, `hcxtools`, a Python venv, `openssl`, `curl`;
2. copy the app into `/opt/pwna-server` and build its venv;
3. write `/opt/pwna-server/.env` with a **randomly generated API key**;
4. install and start the `pwna-server` systemd service (auto-starts on boot);
5. print the API key — **copy it**, the pwnagotchi needs it.

### Customising the install

Every default can be overridden with an env var in front of the command:

| Variable          | Default                   | What it is |
|-------------------|---------------------------|------------|
| `PREFIX`          | `/opt/pwna-server`        | Install directory |
| `PWNA_BIND`       | `127.0.0.1`               | Listen address (see step 3) |
| `PWNA_PORT`       | `8080`                    | Listen port |
| `PWNA_UPLOAD_DIR` | `/captures`               | Where uploads + `found.pot` land |
| `PWNA_WORDLIST`   | `/wordlists/rockyou.txt`  | Wordlist hashcat uses |
| `PWNA_API_KEY`    | *(generated)*             | Set your own instead of a random one |

Example — bind to a Tailscale IP on a custom port with your own key:

```bash
sudo PWNA_BIND=100.101.102.103 PWNA_PORT=9000 PWNA_API_KEY=my-secret ./install.sh
```

You can edit `/opt/pwna-server/.env` by hand at any time, then
`sudo systemctl restart pwna-server`.

---

## 2. Add a wordlist

The cracker needs a wordlist. The installer doesn't ship one (they're large).
Grab the classic `rockyou.txt`:

```bash
sudo ./get-wordlist.sh
```

This downloads `rockyou.txt` (~133 MB) to the path in your `.env`
(`/wordlists/rockyou.txt` by default). To use your own list instead:

```bash
sudo DEST=/wordlists/mine.txt URL=https://example.com/mine.txt ./get-wordlist.sh
# then set PWNA_WORDLIST=/wordlists/mine.txt in .env and restart the service
```

Check it's seen:

```bash
curl -s http://127.0.0.1:8080/health
# {"status":"ok","upload_dir":"/captures","wordlist_present":true}
```

---

## 3. Choose how the pwnagotchi reaches the server

By default the service binds `127.0.0.1`, so it is **not exposed on the
network** — the safest option. You pick one of:

### Option A — SSH tunnel (recommended, default)

Keep `PWNA_BIND=127.0.0.1`. The pwnagotchi opens an SSH forward to the server
and talks to it over loopback. The client script does this for you when you set
the `PWNA_SSH_*` vars (step 4). Nothing extra to open on the server beyond SSH.

### Option B — Tailscale / VPN

Put both devices on a [Tailscale](https://tailscale.com) tailnet, set
`PWNA_BIND` to the server's tailnet IP, restart, and point the client's
`PWNA_URL` at `http://<tailnet-ip>:8080`. No SSH tunnel needed.

### Option C — LAN (least private)

Set `PWNA_BIND=0.0.0.0` and point the client at the server's LAN IP. Only do
this on a trusted LAN — anyone who can reach the port can submit uploads (they
still need the API key, but it's now exposed to the whole network).

---

## 4. Install the client on the pwnagotchi

Copy the `client/` folder onto the pwnagotchi (as root — that's where
`/root/handshakes` lives):

```bash
scp -r client root@<pwnagotchi>:/root/pwna-client
ssh root@<pwnagotchi>
cd /root/pwna-client
cp .env.example .env
nano .env        # paste the API key; set PWNA_SSH_HOST etc (see below)
apt-get install -y hcxtools   # if not already present
chmod +x pwna-upload.sh
```

Fill in `.env`:

| Variable             | Set it to |
|----------------------|-----------|
| `PWNA_API_KEY`       | the key `install.sh` printed |
| `PWNA_HANDSHAKE_DIR` | usually `/root/handshakes` (pwnagotchi default) |
| `PWNA_URL`           | for Option A leave `http://127.0.0.1:8080`; for B/C use the server's reachable URL |
| `PWNA_SSH_HOST`      | Option A: the server's IP/host (opens the tunnel). B/C: leave empty |
| `PWNA_SSH_USER`/`PWNA_SSH_PORT` | your SSH login on the server |
| `PWNA_SERVER_PORT` / `PWNA_LOCAL_PORT` | match the server port; local port is any free port |

Test connectivity, then do a run:

```bash
./pwna-upload.sh test       # should print the /health JSON
./pwna-upload.sh            # converts + uploads any new handshakes
./pwna-upload.sh results    # prints cracked PSKs (BSSID:...:ESSID:password)
```

The client remembers what it has already sent in a `.uploaded` file, so it only
uploads new captures each run.

### Run it automatically

A pwnagotchi is only online intermittently, so the best approach is
**event-driven**: upload the moment the server becomes reachable (e.g. as soon
as Tailscale or the SSH tunnel comes up), then keep flushing new captures while
it stays online. The `install-client.sh` script sets this up for you:

```bash
cd /root/pwna-client     # or wherever you copied client/
sudo ./install-client.sh
```

That installs `hcxtools`, drops the client into `/root/pwna-client`, and
installs the **`pwna-watch`** systemd service (`Restart=always`). The watcher:

- probes reachability continuously (every `PWNA_WATCH_OFFLINE_INTERVAL`s, default 20s);
- the instant the server answers, it flushes all pending handshakes;
- while online it re-checks for newly captured handshakes every
  `PWNA_WATCH_ONLINE_INTERVAL`s (default 120s);
- when connectivity drops it goes quiet and waits — no cron, no fixed schedule.

> **Why a watcher and not a Tailscale "on-connect" hook?** Tailscale brings up
> its own `tailscale0` interface outside NetworkManager/dhcpcd, so interface-up
> dispatcher scripts usually don't fire for it. Probing reachability works
> regardless of how the device gets online.

Manage it like any service:

```bash
systemctl status pwna-watch
journalctl -u pwna-watch -f        # watch it flush on reconnect
```

**Unattended tunnels (Option A):** for the SSH forward to open without a
password prompt, put the pwnagotchi's SSH **public key** in the server user's
`~/.ssh/authorized_keys`.

#### Alternative: cron poll

If you'd rather not run a daemon, a simple cron poll still works (every 15 min):

```bash
*/15 * * * * /root/pwna-client/pwna-upload.sh >> /var/log/pwna-upload.log 2>&1
```

---

## 5. Reading results

Cracked passwords accumulate in the server's potfile
(`/captures/found.pot` by default). Fetch them any time:

```bash
# from the pwnagotchi
./pwna-upload.sh results

# or directly on the server
curl -s -H "X-API-Key: <key>" http://127.0.0.1:8080/results
```

Each line is hashcat's `22000` potfile format, ending in the recovered
`ESSID:password`.

---

## 6. Operating it

```bash
systemctl status pwna-server        # is it running?
journalctl -u pwna-server -f        # live logs
systemctl restart pwna-server       # after editing .env
hashcat -m 22000 ... --show         # (on server) re-show cracked results
```

Updating to a newer version: `git pull` then `sudo ./install.sh` again — it's
idempotent and **won't overwrite your existing `.env`**.

Removing it entirely:

```bash
sudo ./uninstall.sh                 # keep captures + wordlist
sudo PURGE_DATA=1 ./uninstall.sh    # also delete /captures and /wordlists
```

---

## Troubleshooting

| Symptom | Cause / fix |
|---------|-------------|
| `/upload` returns **503** | Wordlist missing — run `sudo ./get-wordlist.sh`, check `/health`. |
| `/upload` returns **401** | API key mismatch between client `.env` and server `.env`. |
| `/upload` returns **400** | File isn't a `.22000`; the client converts for you — check `hcxtools` is installed on the pwnagotchi. |
| client: `hcxpcapngtool not found` | `apt-get install hcxtools` on the pwnagotchi. |
| `test` can't connect | Tunnel/VPN not up, wrong `PWNA_URL`, or `PWNA_BIND` not reachable. See step 3. |
| results empty but uploads succeeded | hashcat is still running or the PSK isn't in your wordlist. Watch `journalctl -u pwna-server -f`. |
| service won't start | `journalctl -u pwna-server -e` — usually a bad `.env` value or port already in use. |

---

## Reference: API

All endpoints except `/health` require the header `X-API-Key: <PWNA_API_KEY>`.

| Method | Path       | Body / result |
|--------|------------|---------------|
| GET    | `/health`  | `{status, wordlist_present, upload_dir}` — no key required |
| POST   | `/upload`  | multipart form field `file=<name>.22000` → starts hashcat, returns `OK` |
| GET    | `/results` | the raw `found.pot` text, or `404` if nothing cracked yet |
