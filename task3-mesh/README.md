# Task 3 — Service Mesh & Zero-Trust (Istio)

Identity-based zero-trust between services: STRICT mTLS + default-deny
authorization keyed on workload identity, with a Kubernetes NetworkPolicy layer
underneath. **Verified live** — evidence in [`evidence/`](evidence/).

## The restricted-PSS × Istio tension (and how it's resolved)

Task 1 enforces **restricted** Pod Security + Kyverno `drop: ALL`. Istio's
default sidecar injection adds an `istio-init` container that needs
`NET_ADMIN`/`NET_RAW` to program iptables — which restricted PSS **rejects**.
Resolution: the **Istio CNI plugin**, which moves traffic redirection to a
node-level CNI so app Pods need no elevated capabilities. Result — injected pods
are `2/2` and *still* pass restricted PSS + Kyverno. This is the correct way to
run a mesh in a hardened namespace.

## Controls

| Control | Manifest | Enforced |
|---------|----------|----------|
| STRICT mTLS | [`istio/peer-authentication.yaml`](istio/peer-authentication.yaml) | Plaintext refused mesh-wide |
| Default-deny authz | [`istio/authorization-policies.yaml`](istio/authorization-policies.yaml) | Empty-spec policy denies all |
| Identity allow | same | Only `sa/reporting` → ledger-api, on named methods/paths |
| NetworkPolicy | [`networkpolicy/networkpolicy.yaml`](networkpolicy/networkpolicy.yaml) | L3/L4 default-deny + allows |
| Ingress GW TLS (bonus) | [`istio/ingress-gateway-canary.yaml`](istio/ingress-gateway-canary.yaml) | TLS terminates at gateway |
| Canary 90/10 (bonus) | same | Weighted VirtualService + subsets |

## Proof (evidence/01-zero-trust-proof.txt)

Three clients, one target (`ledger-api`):

| Client | mTLS identity | Authorized? | Result |
|--------|---------------|-------------|--------|
| `reporting` (sidecar, `sa/reporting`) | ✅ valid SPIFFE | ✅ allowed | **HTTP 200** + masked PANs |
| `plaintext-attacker` (no sidecar) | ❌ none | — | **HTTP 000 / conn reset** — STRICT mTLS refuses |
| `untrusted-client` (sidecar, `sa/untrusted`) | ✅ valid SPIFFE | ❌ not allowed | **HTTP 403 `RBAC: access denied`** |

The middle row proves **transport** zero-trust (no identity → no connection);
the bottom row proves **identity** zero-trust (valid transport, wrong identity →
denied). Authorization is keyed on the SPIFFE principal
`cluster.local/ns/payments/sa/reporting`, **not IP**.

## How workload certificates are issued & rotated

- **Identity** = SPIFFE ID derived from the Pod's ServiceAccount:
  `spiffe://cluster.local/ns/payments/sa/<sa>`.
- **Issuance:** on start, each sidecar's agent creates a private key in-memory
  and sends a CSR to **istiod** (the mesh CA), authenticating with its
  projected SA JWT. istiod validates the token against the Kubernetes
  TokenReview API and issues a short-lived X.509-SVID (default **24h**).
- **Rotation:** the agent auto-rotates well before expiry (~at ½ lifetime); keys
  never touch disk and never leave the pod. No human action, no long-lived certs.
- **Trust root:** istiod's CA. In production, back it with an offline root via
  `cacerts` (or SPIRE / cert-manager `istio-csr`) so the mesh root is a real,
  rotable PKI rather than a self-signed istiod key.

## Layering — what each catches that the other doesn't

- **Istio (L7, identity):** cryptographic workload identity, per-method/path
  authz, automatic mTLS. Blind to traffic that never reaches a sidecar.
- **NetworkPolicy (L3/L4, network):** blocks pod-to-pod at the IP/port level —
  including traffic aimed straight at a Pod IP that bypasses the sidecar, and
  egress. Blind to identity.
- Lateral movement requires defeating **both**. We confirmed NetworkPolicy is
  actually enforced here: with the policies present the north-south path timed
  out (kindnet dropping the packets); removing them changed the failure mode —
  i.e. kindnet is enforcing L3/L4, not just storing the objects.

## PCI CDE tie-in (bonus)

The `payments` namespace **is** the cardholder-data environment. STRICT mTLS +
default-deny authz makes the CDE boundary an *identity* boundary: only named,
attested workloads reach `ledger-api`. This directly supports PCI DSS
segmentation (Req 1), encryption of CHD in transit (Req 4), and least-privilege
access (Req 7) — and shrinks audit scope to the workloads inside the mesh.

## Reproduce

```bash
istioctl install --set profile=demo --set components.cni.enabled=true -y
kubectl label ns payments istio-injection=enabled --overwrite
kubectl -n payments rollout restart deploy/ledger-api deploy/reporting   # inject sidecars
kubectl apply -f istio/peer-authentication.yaml -f istio/authorization-policies.yaml
kubectl apply -f networkpolicy/networkpolicy.yaml
kubectl apply -f istio/test-workloads.yaml
./scripts/zero-trust-demo.sh        # the 3-client proof
```

> **Gotcha:** don't port-forward the Istio gateway to local `8443` — kind maps
> hostPort `8443`→ingress-nginx, so you'd hit nginx (502), not Istio. Use another
> local port (evidence uses `19443`).
