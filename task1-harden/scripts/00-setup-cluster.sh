#!/usr/bin/env bash
# Bootstrap the local kind cluster + shared platform components used by all
# tasks: ingress-nginx, Sealed Secrets controller, and Kyverno.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

echo ">> Creating kind cluster 'dodo'"
kind create cluster --config "${HERE}/kind-config.yaml" --wait 120s || true

echo ">> Installing ingress-nginx"
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.11.3/deploy/static/provider/kind/deploy.yaml
kubectl -n ingress-nginx wait --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller --timeout=180s

echo ">> Installing Sealed Secrets controller (Bitnami)"
kubectl apply -f https://github.com/bitnami-labs/sealed-secrets/releases/download/v0.27.1/controller.yaml
kubectl -n kube-system wait --for=condition=available deploy/sealed-secrets-controller --timeout=180s

echo ">> Installing Kyverno"
helm repo add kyverno https://kyverno.github.io/kyverno/ >/dev/null 2>&1 || true
helm repo update >/dev/null
helm install kyverno kyverno/kyverno -n kyverno --create-namespace --wait \
  --set admissionController.replicas=1 \
  --set backgroundController.replicas=1 \
  --set cleanupController.replicas=1 \
  --set reportsController.replicas=1

echo ">> Cluster ready."
kubectl get nodes
