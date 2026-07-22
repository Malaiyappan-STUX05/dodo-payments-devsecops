#!/usr/bin/env bash
# Demonstrate ArgoCD drift detection + self-heal.
#   1. App is Synced/Healthy from git.
#   2. Operator does a manual `kubectl edit` (scale to 1 replica) — drift.
#   3. ArgoCD detects OutOfSync and self-heals back to the git-declared 3.
set -uo pipefail

echo "### 1) initial state (expect Synced / Healthy, 3 replicas) ###"
kubectl -n argocd get application ledger-api -o jsonpath='sync={.status.sync.status} health={.status.health.status}{"\n"}'
kubectl -n payments get deploy ledger-api -o jsonpath='replicas={.spec.replicas}{"\n"}'

echo; echo "### 2) MANUAL DRIFT — scale ledger-api to 1 replica out-of-band ###"
kubectl -n payments scale deploy/ledger-api --replicas=1
kubectl -n payments get deploy ledger-api -o jsonpath='replicas_now={.spec.replicas}{"\n"}'

echo; echo "### 3) wait for ArgoCD to detect + self-heal (up to 3 min) ###"
for i in $(seq 1 36); do
  REP=$(kubectl -n payments get deploy ledger-api -o jsonpath='{.spec.replicas}')
  SYNC=$(kubectl -n argocd get application ledger-api -o jsonpath='{.status.sync.status}')
  echo "  t=$((i*5))s  replicas=$REP  sync=$SYNC"
  if [ "$REP" = "3" ] && [ "$SYNC" = "Synced" ]; then
    echo "### SELF-HEAL COMPLETE — git state restored ###"; exit 0
  fi
  sleep 5
done
echo "### timed out waiting for self-heal ###"; exit 1
