#!/usr/bin/env bash
# Turn the plaintext example Secret into a committable SealedSecret.
# Requires: kubeseal, and the sealed-secrets controller running in-cluster.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SECRETS_DIR="${HERE}/../manifests/secrets"

# Generate a real random tokenization key so we never ship a placeholder.
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
sed "s/TOKENIZATION_KEY: \"ROTATE_ME\"/TOKENIZATION_KEY: \"$(openssl rand -hex 32)\"/" \
    "${SECRETS_DIR}/secret.plain.example.yaml" > "$TMP"

echo ">> Sealing secret with the in-cluster controller public key"
kubeseal --controller-namespace kube-system \
         --controller-name sealed-secrets-controller \
         --format yaml < "$TMP" > "${SECRETS_DIR}/secret.sealed.yaml"

echo ">> Wrote ${SECRETS_DIR}/secret.sealed.yaml (safe to commit)."
grep -q "encryptedData" "${SECRETS_DIR}/secret.sealed.yaml" && echo "   verified: contains encryptedData"
