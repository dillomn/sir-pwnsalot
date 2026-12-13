"""
pwna-server — handshake-cracking receiver for a pwnagotchi.

A pwnagotchi captures WPA handshakes, converts them to hashcat's .22000
format and uploads them here. The server runs hashcat -m 22000 against a
wordlist and exposes the cracked results.

Authorized use only: crack handshakes for networks you own / are permitted
to test (e.g. Brooks37). All config comes from the environment — see
.env.example. Runs behind gunicorn under systemd (see pwna-server.service).
"""
import os
import subprocess
from flask import Flask, request, jsonify

app = Flask(__name__)

API_KEY = os.environ.get("PWNA_API_KEY", "")
UPLOAD_DIR = os.environ.get("PWNA_UPLOAD_DIR", "/captures")
WORDLIST = os.environ.get("PWNA_WORDLIST", "/wordlists/rockyou.txt")
POTFILE = os.path.join(UPLOAD_DIR, "found.pot")

os.makedirs(UPLOAD_DIR, exist_ok=True)


def _authorized():
    # Constant-ish check; an empty API_KEY means "deny everything".
    return bool(API_KEY) and request.headers.get("X-API-Key") == API_KEY


@app.route("/health", methods=["GET"])
def health():
    return jsonify(
        status="ok",
        wordlist_present=os.path.exists(WORDLIST),
        upload_dir=UPLOAD_DIR,
    ), 200


@app.route("/upload", methods=["POST"])
def upload():
    if not _authorized():
        return "Unauthorized", 401

    if "file" not in request.files:
        return "No file provided", 400

    f = request.files["file"]
    # basename() so an uploaded name can't escape UPLOAD_DIR
    fn = os.path.basename(f.filename or "")
    if not fn.endswith(".22000"):
        return "Invalid file type (expected .22000)", 400

    if not os.path.exists(WORDLIST):
        return "Wordlist missing on server", 503

    path = os.path.join(UPLOAD_DIR, fn)
    f.save(path)
    app.logger.info("received %s, starting hashcat", fn)

    # Fire-and-forget; results land in the shared potfile and are read via /results.
    subprocess.Popen([
        "hashcat",
        "-m", "22000",
        path,
        WORDLIST,
        "--potfile-path", POTFILE,
        "--quiet",
    ])

    return "OK", 200


@app.route("/results", methods=["GET"])
def results():
    if not _authorized():
        return "Unauthorized", 401

    if not os.path.exists(POTFILE):
        return "No results yet", 404

    with open(POTFILE, "r") as fh:
        return fh.read(), 200, {"Content-Type": "text/plain"}


if __name__ == "__main__":
    # Dev only. In production gunicorn serves app:app (see the systemd unit).
    app.run(host=os.environ.get("PWNA_BIND", "127.0.0.1"),
            port=int(os.environ.get("PWNA_PORT", "8080")))
