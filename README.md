# Dodo Payments — Security & DevOps Engineer Assessment

Harden a PCI-scope payments microservice (`ledger-api`) end to end, prove the
controls work, then attack it. Everything runs **free and local** — a `kind`
cluster + GitHub Actions; no cloud account.

> **One thread through all four tasks:** the starter `ledger-api` ships real
> vulnerabilities (RCE, SSRF, PAN disclosure, plaintext `sk_live_…` secret,
> root container, ancient deps). Task 4 **proves** them with working exploits;
> Tasks 1–3 **fix and contain** every one; the pentest report maps each finding
> back to the exact control that stops it.

## Tasks

| Task | Folder | What & proof | Verified live |
|------|--------|--------------|:---:|
| 1 — Deploy & harden | [`task1-harden/`](task1-harden/) | non-root/RO-FS/seccomp, least-priv RBAC, Sealed Secrets, Kyverno + PSS; insecure Deploy **rejected** | ✅ |
| 2 — Secure CI/CD | [`task2-cicd/`](task2-cicd/) · [`ci.yml`](.github/workflows/ci.yml) | build→SAST/CVE/secret/image scan→cosign keyless sign+SLSA→GHCR; ArgoCD GitOps self-heal | ✅ (pipeline runs on push) |
| 3 — Mesh & zero-trust | [`task3-mesh/`](task3-mesh/) | Istio STRICT mTLS + default-deny identity authz; NetworkPolicy; gateway TLS + canary | ✅ |
| 4 — Recon & pentest | [`task4-pentest/`](task4-pentest/) | passive OSINT on dodopayments.tech; 7 findings w/ CVSS + PoC on the bundled app | ✅ |

Each task folder has its own README, manifests/code, `scripts/`, and captured
`evidence/`.

## Architecture

```mermaid
flowchart TB
  subgraph Dev["Developer / GitOps"]
    GH["GitHub Actions CI\ngitleaks · Semgrep · Trivy · cosign(keyless)+SLSA"]
    ARGO["ArgoCD\n(drift + self-heal)"]
  end
  GH -- "signed image\nghcr.io/…@sha256" --> GHCR[("GHCR")]
  GH -- SARIF --> SEC["GitHub Security tab"]
  ARGO -- "sync desired state" --> NS

  subgraph K8s["kind cluster"]
    subgraph Adm["Admission (Task 1)"]
      KY["Kyverno\nno-root · no-latest · verify-signature"]
      PSS["Pod Security\n= restricted"]
    end
    subgraph NS["namespace: payments (PCI CDE · Istio mesh)"]
      direction LR
      RPT["reporting\n(sa/reporting)"] ==>|"mTLS + authz allow"| LAPI["ledger-api\nnon-root · RO-fs · drop-ALL\n(sa/ledger-api)"]
      ATK["plaintext-attacker\n(no sidecar)"] -.->|"STRICT mTLS: refused"| LAPI
      UNT["untrusted-client\n(wrong SA)"] -.->|"authz: 403"| LAPI
      SS["SealedSecret → Secret"] --> LAPI
    end
    GHCR -.->|verified pull| KY
    GW["Istio Ingress GW\nTLS term · 90/10 canary"] ==> LAPI
    NP["NetworkPolicy\ndefault-deny L3/L4"] -.-> NS
  end
```

Rendered diagram notes: [`docs/architecture/`](docs/architecture/).

## Quick start (full local stack)

```bash
# platform: kind + ingress-nginx + sealed-secrets + kyverno
./task1-harden/scripts/00-setup-cluster.sh
# Task 1: build/seal/deploy + admission demo
docker build -t ledger-api:1.0.0 ./task1-harden/app && kind load docker-image ledger-api:1.0.0 --name dodo
./task1-harden/scripts/seal-secret.sh
kubectl apply -f task1-harden/policies/ -f task1-harden/manifests/base/namespace.yaml
./task1-harden/scripts/demo-admission.sh
# Task 3: mesh + zero-trust proof
istioctl install --set profile=demo --set components.cni.enabled=true -y
kubectl apply -f task3-mesh/istio/ -f task3-mesh/networkpolicy/
./task3-mesh/scripts/zero-trust-demo.sh
# Task 4: pentest the bundled app
./task4-pentest/scripts/exploit.sh
```

## Evaluation-criteria map

| Criterion | Where |
|-----------|-------|
| Security hardening | T1: least-priv, secrets hygiene, admission guardrails, defence-in-depth |
| Zero-trust & networking | T3: working mTLS, identity authz, NetworkPolicy segmentation |
| Secure delivery | T2: gating scans, keyless signing + SLSA, GitOps self-heal |
| Offensive skill | T4: disciplined recon, reproducible CVSS-scored findings, remediations |
| Automation & quality | scripts + kustomize + CI; captured `evidence/` per task |
| Judgement | trade-offs called out (PSS×Istio→CNI, fixable-only CVE gating, zero-RBAC SA) |

## Environment

Windows 11 + Docker Desktop, `kind` v0.32 (k8s v1.36), Istio 1.24, ArgoCD 2.13,
Kyverno, Sealed Secrets, Trivy. See per-task READMEs for versions and reproduce
steps.
