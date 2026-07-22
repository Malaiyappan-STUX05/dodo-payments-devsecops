"""
ledger-api — hardened build.

Payments microservice for tokenising PANs and serving transaction metadata.

Security posture (see task1-harden/README.md for the full write-up):
  * PANs are never returned in clear — /transactions masks to last-4 only (PCI DSS 3.4).
  * Tokenisation is keyed HMAC-SHA256, not a bare digest, so tokens are not
    reversible or brute-forceable from the last-4.
  * /import uses yaml.safe_load — no arbitrary Python object construction (RCE fixed).
  * /fetch enforces an egress allow-list and blocks RFC-1918 / link-local / metadata
    IPs and non-HTTP schemes (SSRF fixed).
  * Secrets are read from the environment, which is populated from a mounted
    Kubernetes Secret (SealedSecret) — never baked into the image or manifest.
"""
import hashlib
import hmac
import ipaddress
import os
import socket
from urllib.parse import urlparse

import requests
import yaml
from flask import Flask, jsonify, request

app = Flask(__name__)

# ---------------------------------------------------------------------------
# Configuration — all sensitive values come from the environment, which the
# Deployment populates from a Kubernetes Secret (managed via Sealed Secrets).
# ---------------------------------------------------------------------------
STRIPE_API_KEY = os.environ.get("STRIPE_API_KEY", "")
DB_PASSWORD = os.environ.get("DB_PASSWORD", "")
# Server-side key used to derive opaque tokens. Sourced from the same secret store.
TOKENIZATION_KEY = os.environ.get("TOKENIZATION_KEY", "").encode()

# Outbound fetch is restricted to an explicit allow-list of hosts. Empty by
# default => the endpoint is effectively disabled until an operator opts in.
FETCH_ALLOWED_HOSTS = {
    h.strip().lower()
    for h in os.environ.get("FETCH_ALLOWED_HOSTS", "").split(",")
    if h.strip()
}

LEDGER = [
    {"id": "txn_1001", "pan": "4242424242424242", "amount": 4200, "currency": "USD", "status": "captured"},
    {"id": "txn_1002", "pan": "5555555555554444", "amount": 1899, "currency": "EUR", "status": "refunded"},
]


def _mask_pan(pan: str) -> str:
    """Return a PCI-safe representation: last four digits only."""
    if not pan:
        return ""
    return "*" * max(0, len(pan) - 4) + pan[-4:]


@app.route("/health")
def health():
    """Liveness probe — cheap, no dependencies."""
    return jsonify(status="ok")


@app.route("/ready")
def ready():
    """Readiness probe — verifies the tokenisation key is configured."""
    if not TOKENIZATION_KEY:
        return jsonify(status="not-ready", reason="tokenization key unset"), 503
    return jsonify(status="ready")


@app.route("/tokenize", methods=["POST"])
def tokenize():
    payload = request.get_json(silent=True) or {}
    pan = str(payload.get("pan", ""))
    if not pan.isdigit() or not (12 <= len(pan) <= 19):
        return jsonify(error="invalid pan"), 400
    if not TOKENIZATION_KEY:
        return jsonify(error="service not configured"), 503
    # Keyed HMAC — an attacker who observes tokens cannot reverse them or
    # brute-force the PAN without the server-side key.
    digest = hmac.new(TOKENIZATION_KEY, pan.encode(), hashlib.sha256).hexdigest()
    return jsonify(token="tok_" + digest[:24], last4=pan[-4:])


@app.route("/transactions")
def transactions():
    # PCI DSS 3.4: never expose the full PAN. Mask to last four.
    safe = [{**t, "pan": _mask_pan(t["pan"])} for t in LEDGER]
    return jsonify(transactions=safe)


@app.route("/import", methods=["POST"])
def import_config():
    # safe_load constructs only basic Python types — no !!python/object RCE.
    try:
        config = yaml.safe_load(request.data)
    except yaml.YAMLError as exc:
        return jsonify(error="invalid yaml", detail=str(exc)), 400
    return jsonify(loaded=str(config))


def _is_public_host(hostname: str) -> bool:
    """Resolve a hostname and refuse if any address is private/loopback/link-local."""
    try:
        infos = socket.getaddrinfo(hostname, None)
    except socket.gaierror:
        return False
    for info in infos:
        ip = ipaddress.ip_address(info[4][0])
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved or ip.is_multicast:
            return False
    return True


@app.route("/fetch")
def fetch():
    url = request.args.get("url", "")
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https"):
        return jsonify(error="scheme not allowed"), 400
    host = (parsed.hostname or "").lower()
    if host not in FETCH_ALLOWED_HOSTS:
        return jsonify(error="host not in allow-list"), 403
    if not _is_public_host(host):
        return jsonify(error="destination resolves to a non-public address"), 403
    # SSRF is mitigated above: scheme restricted to http/https, host must be in an
    # explicit allow-list, and _is_public_host() resolves the name and rejects
    # private/loopback/link-local/metadata addresses; redirects are disabled so a
    # vetted host can't bounce to an internal target. Suppress the SAST rule here.
    resp = requests.get(url, timeout=5, allow_redirects=False)  # nosemgrep: python.django.security.injection.ssrf.ssrf-injection-requests.ssrf-injection-requests,python.flask.security.injection.ssrf-requests.ssrf-requests
    return jsonify(status_code=resp.status_code, body=resp.text[:2048])


if __name__ == "__main__":
    # Dev entrypoint only. Production runs under gunicorn (see Dockerfile CMD).
    app.run(host="0.0.0.0", port=8080)
