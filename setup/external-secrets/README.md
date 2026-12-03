# Bitwarden Secrets Manager bootstrap

Run these commands from the repository root. The Kubernetes context is `k3s-lab-01`. Install [cert-manager](../../kubernetes/helm/#cert-manager) first.

## Install the operator and SDK server

```sh
kube() { kubectl --context k3s-lab-01 "$@"; }

manifests=kubernetes/manifests
kube apply -f "$manifests/external-secrets/external-secrets-Namespace.yaml"
kube apply -f "$manifests/external-secrets/"
kube -n external-secrets wait --for=condition=Ready certificate --all --timeout=120s
kube apply -f "$manifests/external-dns/external-dns-Namespace.yaml"

helm --kube-context k3s-lab-01 upgrade --install external-secrets \
  oci://ghcr.io/external-secrets/charts/external-secrets --version 2.15.0 \
  --namespace external-secrets --values kubernetes/helm/external-secrets/values.yaml \
  --wait --timeout 5m
```

The SDK server uses a `ClusterIP` service and a certificate issued by the lab's internal CA. The SDK loads its serving certificate at startup. After cert-manager renews the certificate, run `kube -n external-secrets rollout restart deployment/bitwarden-sdk-server` and wait for its rollout before the previous certificate expires. [Bitwarden provider](https://external-secrets.io/latest/provider/bitwarden-secrets-manager/)

## Connect the project

In Bitwarden Secrets Manager, create the `oracle-k3s-lab` project and the `oracle-k3s-lab-eso` machine account. Give the machine account `Can read` access to that project and generate its access token. Obtain the organization and project UUIDs from the Bitwarden console. The supplied store template targets Bitwarden US. For an EU account, use the API and identity endpoints for that region. [Bitwarden access tokens](https://bitwarden.com/help/access-tokens/) · [Bitwarden server regions](https://bitwarden.com/help/server-geographies/)

In Bash, read the token from a hidden prompt and send it to the Kubernetes API on stdin. Keep the bearer token out of Git and Terraform state.

```bash
read -r -s -p 'Bitwarden machine-account token: ' bitwarden_token
printf '\n'
if [ -n "$bitwarden_token" ]; then
  printf '%s' "$bitwarden_token" |
    kube -n external-secrets create secret generic bitwarden-access-token \
      --from-file=token=/dev/stdin --dry-run=client -o yaml |
    kube apply --server-side -f -
fi
unset bitwarden_token
```

Export `BITWARDEN_ORGANIZATION_ID` and `BITWARDEN_PROJECT_ID` with the UUIDs before applying the template. The resulting store permits requests from `cert-manager` and `external-dns`.

```sh
: "${BITWARDEN_ORGANIZATION_ID:?Set the Bitwarden organization UUID}"
: "${BITWARDEN_PROJECT_ID:?Set the Bitwarden project UUID}"
envsubst '${BITWARDEN_ORGANIZATION_ID} ${BITWARDEN_PROJECT_ID}' \
  < setup/external-secrets/bitwarden-ClusterSecretStore.yaml.example |
  kube apply --server-side -f -
kube wait --for=condition=Ready clustersecretstore/bitwarden --timeout=120s
```

## Sync the Cloudflare tokens

Create one item per token in the `oracle-k3s-lab` project. Use the exact Bitwarden item names below. Grant each Cloudflare account API token `DNS Write` and `Zone Read` for the `javazap.dev` zone. Set `--zone-id-filter` to that zone's ID when deploying ExternalDNS with the scoped token. [Cloudflare account tokens](https://developers.cloudflare.com/fundamentals/api/get-started/account-owned-tokens/) · [ExternalDNS Cloudflare credentials](https://kubernetes-sigs.github.io/external-dns/latest/docs/tutorials/cloudflare/#creating-cloudflare-credentials)

| Bitwarden item | Kubernetes namespace | Target Secret | Secret key |
| --- | --- | --- | --- |
| `cert-manager-cloudflare-dns01-token` | `cert-manager` | `cloudflare-dns01-token` | `api-token` |
| `external-dns-cloudflare-dns-token` | `external-dns` | `cloudflare-dns-token` | `api-token` |

Apply the corresponding manifest after creating each item. Verify `Ready` on each `ExternalSecret` to confirm an authenticated read and sync.

```sh
kube apply -f "$manifests/cert-manager/cloudflare-dns01-token-ExternalSecret.yaml"
kube apply -f "$manifests/external-dns/cloudflare-dns-token-ExternalSecret.yaml"
kube -n cert-manager wait --for=condition=Ready externalsecret/cloudflare-dns01-token --timeout=120s
kube -n external-dns wait --for=condition=Ready externalsecret/cloudflare-dns-token --timeout=120s
```
