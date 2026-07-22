#!/usr/bin/env bash
# Demonstrate the admission guardrails rejecting the original insecure Deployment,
# then admitting the hardened one. Capture the output for the write-up.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "=================================================================="
echo " 1) Applying the ORIGINAL insecure Deployment  (expected: REJECTED)"
echo "=================================================================="
kubectl apply -f "${HERE}/../policies/demo-insecure-deployment.yaml"
echo
echo "Exit code above should be non-zero. Both Pod Security Admission"
echo "(restricted) and Kyverno should have blocked it."
echo
echo "=================================================================="
echo " 2) Applying the HARDENED Deployment            (expected: ADMITTED)"
echo "=================================================================="
kubectl apply -k "${HERE}/../manifests"
kubectl -n payments rollout status deploy/ledger-api --timeout=120s
