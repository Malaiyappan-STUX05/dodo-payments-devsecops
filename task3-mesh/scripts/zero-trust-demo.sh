#!/usr/bin/env bash
# The 3-client zero-trust proof: authorized (200), plaintext (refused),
# unauthorized identity (403).
set -uo pipefail
ns=payments
REP=$(kubectl -n $ns get pod -l app=reporting -o jsonpath='{.items[0].metadata.name}')
ATK=$(kubectl -n $ns get pod -l app=plaintext-attacker -o jsonpath='{.items[0].metadata.name}')
UNT=$(kubectl -n $ns get pod -l app=untrusted-client -o jsonpath='{.items[0].metadata.name}')

echo "1) AUTHORIZED (reporting SA, mTLS + allowed):"
kubectl -n $ns exec "$REP" -c client -- curl -s -o /dev/null -w "   HTTP %{http_code}\n" http://ledger-api:8080/transactions

echo "2) PLAINTEXT (no sidecar -> STRICT mTLS refuses):"
kubectl -n $ns exec "$ATK" -- curl -s -m 8 -o /dev/null -w "   HTTP %{http_code} (000=refused)\n" http://ledger-api:8080/transactions || echo "   connection reset (refused)"

echo "3) UNAUTHORIZED IDENTITY (untrusted SA, mTLS ok -> authz 403):"
kubectl -n $ns exec "$UNT" -c curl -- curl -s -o /dev/null -w "   HTTP %{http_code}\n" http://ledger-api:8080/transactions
kubectl -n $ns exec "$UNT" -c curl -- curl -s http://ledger-api:8080/transactions; echo
