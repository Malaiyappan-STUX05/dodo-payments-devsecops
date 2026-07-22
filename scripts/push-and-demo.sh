#!/usr/bin/env bash
# Create the public repo, push, then run the ArgoCD self-heal demo.
# Owner is already pinned in the manifests. Requires an authenticated gh
# (gh auth login, or export GH_TOKEN=...).
set -euo pipefail
REPO="dodo-payments-devsecops"
OWNER="$(gh api user -q .login)"
cd "$(git rev-parse --show-toplevel)"

echo ">> creating public repo + pushing as $OWNER"
gh repo create "$REPO" --public --source=. --remote=origin --push

echo ">> ArgoCD self-heal demo against the pushed repo"
kubectl apply -f task2-cicd/argocd/project.yaml -f task2-cicd/argocd/application.yaml
./task2-cicd/scripts/gitops-selfheal-demo.sh | tee task2-cicd/evidence/selfheal.txt

echo ">> done: https://github.com/$OWNER/$REPO   (CI runs on push: gh run watch)"
