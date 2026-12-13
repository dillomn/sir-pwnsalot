// deploy.mjs — ship pwna-server to VM02 and (re)install it as a systemd service.
//
// Dev/git home is ORB (~/pwna-server); it RUNS on VM02 (192.168.1.197) at
// /opt/pwna-server. Reuses ssh2 + ORB_SSH_PASSWORD from ~/orb (no SSH keys to
// the VMs). Set DRYRUN=1 to print what it would do without touching VM02.
//
//   node deploy.mjs          # real deploy (rebuilds venv, restarts service)
//   DRYRUN=1 node deploy.mjs  # preview
import { Client } from "/home/dillon/orb/node_modules/ssh2/lib/index.js";
import fs from "fs";
import path from "path";
import os from "os";

const HOST = process.env.PWNA_HOST || "192.168.1.197";
const USER = "dillon";
const REMOTE = "/opt/pwna-server";
const STAGE = "/home/dillon/.pwna-deploy"; // staging dir in dillon's home
const DRYRUN = process.env.DRYRUN === "1";

// Files that make up the deployable (git-tracked; never .env or venv).
const FILES = ["app.py", "requirements.txt", "pwna-server.service", ".env.example", "README.md"];

const env = fs.readFileSync("/home/dillon/orb/.env.local", "utf8");
const PW = (env.match(/ORB_SSH_PASSWORD=(.*)/) || [])[1]?.trim().replace(/^["']|["']$/g, "");
if (!PW) { console.error("Could not read ORB_SSH_PASSWORD from ~/orb/.env.local"); process.exit(1); }

const here = path.dirname(new URL(import.meta.url).pathname);

// The privileged half, run once over `sudo -S bash -s` on VM02.
const REMOTE_SCRIPT = `
set -e
echo "[*] installing pwna-server into ${REMOTE}"
mkdir -p ${REMOTE}
cp ${STAGE}/app.py ${STAGE}/requirements.txt ${STAGE}/.env.example ${REMOTE}/

# systemd unit
cp ${STAGE}/pwna-server.service /etc/systemd/system/pwna-server.service

# data dirs
mkdir -p /captures /wordlists

# venv + deps (idempotent)
if [ ! -x ${REMOTE}/venv/bin/gunicorn ]; then
  echo "[*] creating venv + installing requirements"
  python3 -m venv ${REMOTE}/venv
  ${REMOTE}/venv/bin/pip install --upgrade pip >/dev/null
  ${REMOTE}/venv/bin/pip install -r ${REMOTE}/requirements.txt
else
  echo "[*] venv present, syncing requirements"
  ${REMOTE}/venv/bin/pip install -r ${REMOTE}/requirements.txt >/dev/null
fi

# .env: seed from example on first deploy, generate a real API key
if [ ! -f ${REMOTE}/.env ]; then
  echo "[*] seeding ${REMOTE}/.env with a generated API key"
  cp ${REMOTE}/.env.example ${REMOTE}/.env
  KEY=\$(openssl rand -hex 24)
  sed -i "s/^PWNA_API_KEY=.*/PWNA_API_KEY=\$KEY/" ${REMOTE}/.env
  chmod 600 ${REMOTE}/.env
else
  echo "[*] keeping existing ${REMOTE}/.env"
fi

systemctl daemon-reload
systemctl enable pwna-server >/dev/null 2>&1 || true
systemctl restart pwna-server
sleep 1
systemctl --no-pager --full status pwna-server | head -n 6 || true

echo
if [ -f /wordlists/rockyou.txt ]; then
  echo "[ok] wordlist present: /wordlists/rockyou.txt"
else
  echo "[!!] /wordlists/rockyou.txt is MISSING — drop a wordlist there or cracking returns 503."
fi
echo "[*] API key (give this to the pwnagotchi):"
grep '^PWNA_API_KEY=' ${REMOTE}/.env
echo "[done] pwna-server deployed"
`;

function run() {
  const c = new Client();
  c.on("ready", () => {
    c.sftp((err, sftp) => {
      if (err) { console.error(err); process.exit(1); }
      // ensure staging dir, upload files there (dillon-owned, no sudo needed)
      c.exec(`rm -rf ${STAGE} && mkdir -p ${STAGE}`, (e, s) => {
        if (e) { console.error(e); process.exit(1); }
        s.on("close", async () => {
          for (const f of FILES) {
            const local = path.join(here, f);
            if (!fs.existsSync(local)) { console.error(`missing ${f}`); process.exit(1); }
            await new Promise((res, rej) =>
              sftp.fastPut(local, `${STAGE}/${f}`, (er) => (er ? rej(er) : res())));
            console.log(`  staged ${f}`);
          }
          // run privileged install
          c.exec("sudo -S bash -s", (er, st) => {
            if (er) { console.error(er); process.exit(1); }
            st.on("close", () => { c.exec(`rm -rf ${STAGE}`, () => c.end()); })
              .on("data", (d) => process.stdout.write(d));
            st.stderr.on("data", (d) => { const t = d.toString(); if (!/\[sudo\] password/.test(t)) process.stderr.write(d); });
            st.write(PW + "\n");
            st.write(REMOTE_SCRIPT + "\nexit\n");
          });
        }).on("data", () => {});
      });
    });
  }).on("error", (e) => { console.error("CONN", e.message); process.exit(1); })
    .connect({ host: HOST, port: 22, username: USER, password: PW });
}

if (DRYRUN) {
  console.log(`[DRYRUN] would deploy to ${USER}@${HOST}:${REMOTE}`);
  console.log(`[DRYRUN] files: ${FILES.join(", ")}`);
  console.log(`[DRYRUN] remote install script:\n${REMOTE_SCRIPT}`);
} else {
  run();
}
