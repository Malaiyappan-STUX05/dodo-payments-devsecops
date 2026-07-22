# Task 2 — Secure CI/CD Pipeline & Supply Chain

Rebuild the delivery path so security is enforced **by the pipeline**, not by
good intentions. Free GitHub runners + GHCR, no cloud account.

- **Pipeline:** [`/.github/workflows/ci.yml`](../.github/workflows/ci.yml) (lives at
  repo root so Actions runs it; it's the Task 2 deliverable).
- **GitOps:** [`argocd/`](argocd/) — ArgoCD Application + AppProject.

## Pipeline shape

```
        ┌── secrets-scan (gitleaks) ─┐
push ───┼── sast (semgrep) ──────────┼──► build-sign ──► GHCR
        └── deps-scan (trivy fs) ────┘   • build + SBOM + SLSA provenance
                                          • trivy image scan
                                          • cosign keyless sign + attest
                                          • cosign verify (proves the chain)
                                                    │
                                          ArgoCD ◄──┘  (GitOps: drift + self-heal)
```

The three gates run in parallel; `build-sign` only starts if **all** pass
(`needs: [secrets-scan, sast, deps-scan]`).

## Security gates & fail policy

| Gate | Tool | What it catches | **Fail policy** |
|------|------|-----------------|-----------------|
| Secrets | **gitleaks** | Committed keys/tokens (the starter's `sk_live_…`) | **HARD BLOCK** — any verified secret fails the run |
| SAST | **Semgrep** (`p/default,p/python,p/flask`) | `yaml.load` RCE, SSRF, injection sinks | **HARD BLOCK** on `ERROR` severity; all findings → SARIF |
| Dependencies | **Trivy fs** | CVEs in `requirements.txt` / lockfiles | **HARD BLOCK** on **fixable** HIGH/CRITICAL; unfixed → **WARN** |
| Image | **Trivy image** | OS + language CVEs in the built layers | **HARD BLOCK** on **fixable** HIGH/CRITICAL; unfixed → **WARN** |
| Signing | **cosign** (keyless) | Provenance/authenticity | Sign is mandatory; `cosign verify` step **fails the build** if the signature/identity can't be proven |

### How we handle a CVE with no fix yet

`ignore-unfixed: true` on the **enforcing** Trivy steps means an unfixed
HIGH/CRITICAL **warns** (still uploaded to the Security tab via SARIF) instead of
permanently blocking every deploy — you can't patch what upstream hasn't fixed.
The **reporting** Trivy steps still surface it. The disciplined follow-up is a
time-boxed, reviewed exception (e.g. a `.trivyignore` entry with a linked ticket
and expiry) plus a compensating control — not a silent, open-ended ignore.

## Supply-chain integrity

- **Build once, reference by digest.** `docker/build-push-action` pushes and
  emits an immutable `sha256:` digest; every downstream step (scan, sign, verify,
  GitOps) uses `IMAGE@digest`, never a mutable tag.
- **Never `:latest`.** `docker/metadata-action` produces `sha-<commit>`, semver,
  and a pinned `1.0.0` tag. Kyverno (`disallow-latest-tag`, Task 1) rejects
  anything mutable at admission.
- **SBOM + SLSA provenance** generated at build (`sbom: true`,
  `provenance: mode=max`) and attached as attestations.
- **Keyless cosign signing** — OIDC token from the workflow → Fulcio short-lived
  cert → signature logged in the Rekor transparency log. No long-lived keys.
- **The pipeline verifies its own signature** (`cosign verify` with
  `--certificate-identity-regexp` bound to *this* workflow + the GitHub OIDC
  issuer) so a green build is proof the image was signed by our workflow — and
  Kyverno's `verify-image-signatures` (Task 1) enforces the same at admission.

Prove it after a run:

```bash
cosign verify \
  --certificate-identity-regexp "https://github.com/Malaiyappan-STUX05/dodo-payments-devsecops/.github/workflows/ci.yml@.*" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/malaiyappan-stux05/ledger-api:1.0.0
```

## SARIF → Security tab

Semgrep, Trivy-fs, and Trivy-image each upload SARIF via
`github/codeql-action/upload-sarif` under distinct `category:` values, so
findings surface in the repo's **Security → Code scanning** tab with dedupe
across runs.

## GitOps with ArgoCD (source of truth + self-heal)

`argocd/application.yaml` sets `syncPolicy.automated` with `selfHeal: true` and
`prune: true`. Git is authoritative: any out-of-band `kubectl edit` is detected
as **OutOfSync** and reverted to the declared state.

```bash
kubectl apply -f argocd/project.yaml -f argocd/application.yaml
./scripts/gitops-selfheal-demo.sh    # scales to 1 out-of-band; ArgoCD restores 3
```

Evidence of the live drift → self-heal run is in [`evidence/`](evidence/).

## Reproduce

The pipeline runs automatically on push to `main` (see the Actions tab and the
repo Security tab). ArgoCD install: `kubectl apply -n argocd -f
https://raw.githubusercontent.com/argoproj/argo-cd/v2.13.2/manifests/install.yaml`.

## Design decisions

- **Parallel gates, single build.** Fast feedback; the image is built once and
  everything downstream pins its digest — no TOCTOU between scan and deploy.
- **Keyless over key-based signing.** Nothing to store, rotate, or leak;
  identity is the workflow itself, verifiable by anyone via Rekor.
- **Fixable-only enforcement.** Blocks what we can act on, warns on what we
  can't, and keeps full visibility via SARIF — security that ships.
