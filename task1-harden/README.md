# Task 1 — Deploy & Harden the Workload

Turn the starter `ledger-api` from insecure to production-grade on a local
Kubernetes cluster, and prove the guardrails reject the original insecure
Deployment.

> **Verified live** on a 3-node `kind` cluster (k8s v1.36). All evidence in
> [`evidence/`](evidence/).

---

## What the starter shipped (and why each is a problem)

| Area | Starter | Risk |
|------|---------|------|
| Secrets | `STRIPE_API_KEY` (`sk_live_…`) + `DB_PASSWORD` as **plaintext env in git** | Full compromise of the live Stripe account + DB from a repo read |
| Identity | Runs as **root**, default ServiceAccount, token auto-mounted | Container escape → node; SA token usable against the API server |
| Filesystem | Writable root FS | Attacker can drop tooling / modify binaries |
| Kernel | No seccomp, all Linux capabilities | Wide syscall surface for escape |
| Scheduling | No requests/limits, no probes | Noisy-neighbour DoS; dead pods keep serving |
| Image | `:starter` / `:latest`, EOL `python:3.6`, Flask 0.12.2, PyYAML 5.1 | Known RCE/SSRF/deserialisation CVEs; non-reproducible |
| App | Full PAN in `/transactions`, `yaml.load` in `/import`, open `/fetch` | PCI PAN disclosure, **RCE**, **SSRF** |

## What this task delivers

```
task1-harden/
├── app/                         hardened image (multi-stage, non-root, gunicorn) + patched app
├── manifests/
│   ├── base/                    namespace(PSS), configmap, deployments, service, ingress
│   ├── rbac/                    dedicated SAs + developer/operator/admin personas
│   ├── secrets/                 SealedSecret (safe to commit) + plaintext example
│   └── kustomization.yaml       ghcr.io/malaiyappan-stux05 submission target
├── overlays/local/              image override for the locally-built tag
├── policies/                    Kyverno guardrails + the insecure demo Deployment
├── scripts/                     cluster bootstrap, sealing, admission demo
└── evidence/                    captured proof output
```

## Controls implemented

**Workload hardening** — pod + container `securityContext`: `runAsNonRoot`,
`runAsUser: 10001`, `readOnlyRootFilesystem: true`, `capabilities.drop: [ALL]`,
`allowPrivilegeEscalation: false`, `seccompProfile: RuntimeDefault`. Writable
`/tmp` is an in-memory `emptyDir` so the root FS stays read-only. CPU/memory
requests+limits and `liveness`/`readiness` probes on every container.

**Least-privilege identity** — dedicated `ledger-api` ServiceAccount with **no
RBAC at all** and `automountServiceAccountToken: false`. The app never calls the
API server, so the tightest correct scope is *zero* permissions and *no token*.
The named SA still serves as the workload identity for Istio authz in Task 3.

**Secrets out of git** — Bitnami **Sealed Secrets**. `secret.sealed.yaml` holds
only ciphertext that solely the in-cluster controller's private key can decrypt;
it is safe to commit. The plaintext `sk_live_…`/`DB_PASSWORD` are gone (and would
be rotated for real). A server-side `TOKENIZATION_KEY` is added for keyed HMAC
tokenisation.

**Admission guardrails** — **Kyverno** ClusterPolicies (Enforce):
`disallow-run-as-root`, `disallow-latest-tag`, `require-hardened-securitycontext`,
and `verify-image-signatures` (keyless cosign, ties to Task 2). Layered under a
namespace **Pod Security Standard = restricted**, so even without Kyverno the
built-in Pod Security Admission still blocks privileged/root pods.

**Application fixes** — `/transactions` masks PAN to last-4 (PCI DSS 3.4);
`/import` uses `yaml.safe_load` (RCE fixed); `/fetch` enforces an egress
allow-list + blocks RFC-1918/link-local/metadata IPs (SSRF fixed); tokenisation
is keyed HMAC-SHA256, not a bare digest.

## Proof it works (see `evidence/`)

* **Insecure Deployment is rejected** by *both* PSA and Kyverno —
  [`evidence/02-admission-rejection.txt`](evidence/02-admission-rejection.txt).
* **Hardened pods run** non-root with read-only FS; effective securityContext,
  probes, resources, unsealed Secret — [`evidence/01-hardening-state.txt`](evidence/01-hardening-state.txt).
* **App vulns fixed** live — masked PAN, YAML RCE returns `None`, SSRF blocked —
  [`evidence/03-app-vuln-fixes.txt`](evidence/03-app-vuln-fixes.txt).

```
uid=10001(appuser) gid=10001(appuser)                     # non-root
cannot create /evil: Read-only file system                # RO rootfs
"pan":"************4242"                                   # PAN masked
{"loaded":"None"}   # !!python/object/apply:os.system → no RCE
{"error":"host not in allow-list"}                        # SSRF blocked
```

## Reproduce

```bash
# 0. cluster + platform (ingress-nginx, sealed-secrets, kyverno)
./scripts/00-setup-cluster.sh

# 1. build + load the hardened image
docker build -t ledger-api:1.0.0 ./app
kind load docker-image ledger-api:1.0.0 --name dodo

# 2. seal the secret (needs the running controller)
./scripts/seal-secret.sh

# 3. namespace + policies, then the admission demo
kubectl apply -f manifests/base/namespace.yaml
kubectl apply -f policies/01-disallow-root.yaml -f policies/02-disallow-latest-tag.yaml -f policies/04-require-hardened-securitycontext.yaml
./scripts/demo-admission.sh          # insecure REJECTED, hardened ADMITTED
```

> **Local vs submission image.** The committed manifests reference
> `ghcr.io/malaiyappan-stux05/ledger-api` (the signed CI build). For a purely local run,
> `overlays/local` retargets that to the `kind load`-ed `ledger-api:1.0.0`.
> Image-signature enforcement (Kyverno `verify-image-signatures`) is exercised
> end-to-end in Task 2, where cosign actually signs the GHCR image.

## Design decisions / trade-offs

* **Sealed Secrets over SOPS/External Secrets** — no external KMS/cloud account
  needed (assignment runs fully local), yet ciphertext is safe in git and the
  GitOps flow in Task 2 can apply it unchanged.
* **Kyverno *and* PSS** — defence-in-depth. PSS is built-in and cannot be
  bypassed by deleting a webhook; Kyverno adds signature verification and richer,
  message-rich rules PSS can't express.
* **Zero-RBAC ServiceAccount** — least privilege taken literally: the app needs
  nothing from the API, so it gets nothing and its token isn't mounted.
