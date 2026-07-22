#!/usr/bin/env bash
# Run AFTER `gh auth login`. Substitutes the real GitHub owner into all
# manifests, creates the public repo, pushes, then runs the ArgoCD self-heal
# demo against the pushed repo.
set -euo pipefail
REPO="dodo-payments-devsecops"
OWNER="$(gh api user -q .login)"
echo ">> GitHub owner: $OWNER"

cd "$(git rev-parse --show-toplevel)"
echo ">> substituting OWNER -> $OWNER in manifests/workflows"
grep -rl --exclude-dir=.git 'OWNER' . | while read -r f; do
  sed -i "s/OWNER/$OWNER/g" "$f"
done
git add -A && git commit -q -m "chore: pin GitHub owner ($OWNER) in manifests" || true

echo ">> creating public repo + pushing"
gh repo create "$REPO" --public --source=. --remote=origin --push

echo ">> (optional) ArgoCD self-heal demo against the pushed repo"
kubectl apply -f task2-cicd/argocd/project.yaml -f task2-cicd/argocd/application.yaml
kubectl -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced application/ledger-api --timeout=180s || true
./task2-cicd/scripts/gitops-selfheal-demo.sh | tee task2-cicd/evidence-selfheal.txt

echo ">> done. Repo: https://github.com/$OWNER/$REPO"
echo ">> CI runs automatically; watch: gh run watch"
